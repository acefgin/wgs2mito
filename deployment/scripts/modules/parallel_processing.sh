#!/usr/bin/env bash
# Parallel Processing and Monitoring Module
# Handles parallel job execution, monitoring, and coordination

# Function to process a single SRR in parallel context
process_srr_parallel() {
    local srr="$1"
    local srr_type="$2"  # "aligned" or "nonaligned"
    local job_id="$3"
    
    # Set up job-specific environment (preserve original TMPDIR)
    local original_tmpdir="$TMPDIR"
    local job_tmpdir="$TMPDIR/job_${job_id}"
    mkdir -p "$job_tmpdir"
    
    # Use job-specific temp for this process only
    export TMPDIR="$job_tmpdir"
    export TMP="$job_tmpdir"
    export TEMP="$job_tmpdir"
    
    # Set up job-specific logs and status files
    local job_error_log="$TMPDIR/job_${job_id}_error.log"
    local job_success_log="$TMPDIR/job_${job_id}_success.log"
    local job_status_file="$original_tmpdir/job_${job_id}_status.txt"
    export JOB_LOG="$job_success_log"  # For monitor_progress to use
    export JOB_STATUS_FILE="$job_status_file"  # For tracking current file/status
    
    # Initialize job status file
    echo "JOB_ID=$job_id" > "$job_status_file"
    echo "SRR=$srr" >> "$job_status_file"
    echo "TYPE=$srr_type" >> "$job_status_file"
    echo "STATUS=starting" >> "$job_status_file"
    echo "START_TIME=$(date '+%Y-%m-%d %H:%M:%S')" >> "$job_status_file"
    echo "CURRENT_FILE=" >> "$job_status_file"
    echo "CURRENT_SIZE=" >> "$job_status_file"
    echo "STEP=" >> "$job_status_file"
    
    echo "[JOB $job_id] Processing $srr ($srr_type) at $(date)" | tee -a "$job_error_log"
    
    local success=false
    local read_count=0
    
    # Process based on type
    if [[ "$srr_type" == "aligned" ]]; then
        # Update status before processing
        sed -i "s/STATUS=.*/STATUS=processing/" "$job_status_file"
        sed -i "s/STEP=.*/STEP=sam-dump + alignment/" "$job_status_file"
        
        if process_aligned_srr "$srr" "$job_id"; then
            success=true
            read_count=$(samtools view -c "$OUTDIR/bam/${srr}_mito.bam" 2>/dev/null || echo "0")
            # Update final status
            sed -i "s/STATUS=.*/STATUS=completed/" "$job_status_file"
            sed -i "s/STEP=.*/STEP=finished/" "$job_status_file"
        else
            sed -i "s/STATUS=.*/STATUS=failed/" "$job_status_file"
        fi
    else
        # Update status before processing
        sed -i "s/STATUS=.*/STATUS=processing/" "$job_status_file"
        sed -i "s/STEP=.*/STEP=fasterq-dump + alignment/" "$job_status_file"
        
        if process_nonaligned_srr "$srr" "$job_id"; then
            success=true
            read_count=$(samtools view -c "$OUTDIR/bam/${srr}_mito.bam" 2>/dev/null || echo "0")
            # Update final status
            sed -i "s/STATUS=.*/STATUS=completed/" "$job_status_file"
            sed -i "s/STEP=.*/STEP=finished/" "$job_status_file"
        else
            sed -i "s/STATUS=.*/STATUS=failed/" "$job_status_file"
        fi
    fi
    
    # Update counters atomically
    if [[ "$success" == true ]]; then
        atomic_increment "successful" 1
        atomic_append "successful_srrs" "$srr"
        echo "[JOB $job_id] SUCCESS: $srr completed with $read_count reads" | tee -a "$job_success_log"
    else
        atomic_increment "failed" 1
        atomic_append "failed_srrs" "$srr"
        echo "[JOB $job_id] FAILED: $srr" | tee -a "$job_error_log"
    fi
    
    atomic_increment "processed" 1
    
    # Restore original environment
    export TMPDIR="$original_tmpdir"
    export TMP="$original_tmpdir"
    export TEMP="$original_tmpdir"
    
    # Clean up job-specific temp directory but keep status file for monitoring
    rm -rf "$job_tmpdir"
    
    # Mark completion time in status file
    echo "END_TIME=$(date '+%Y-%m-%d %H:%M:%S')" >> "$job_status_file"
    
    return $([[ "$success" == true ]] && echo 0 || echo 1)
}

# Function to display parallel job progress summary
show_parallel_progress() {
    local job_type="$1"  # "aligned" or "nonaligned"
    local total_jobs="$2"
    local background_pid="$3"
    
    local progress_header="${CYAN}Parallel ${job_type} SRR Processing Progress${NC}"
    local start_time=$(date +%s)
    
    echo -e "\n${progress_header}"
    echo -e "${GRAY}$(printf '%.60s' "$(printf '%*s' 60 '' | tr ' ' '-')")${NC}"
    
    # Monitor parallel execution
    local last_completed=0
    local dots_count=0
    
    while kill -0 "$background_pid" 2>/dev/null; do
        local completed=$(find "$TMPDIR" -name "job_*_success.log" -type f 2>/dev/null | wc -l)
        local failed=$(find "$TMPDIR" -name "job_*_error.log" -type f -exec grep -l "FAILED:" {} \; 2>/dev/null | wc -l)
        local active=$((total_jobs - completed - failed))
        
        local elapsed=$(($(date +%s) - start_time))
        local mins=$((elapsed / 60))
        local secs=$((elapsed % 60))
        
        # Update progress display every 2 seconds with timestamp validation for accuracy
        dots_count=$(((dots_count + 1) % 4))
        local dots=$(printf "%.*s" $dots_count "...")
        
        if [[ "$USE_COLORS" == "true" ]]; then
            printf "\r${CLEAR_LINE}${BLUE}Status:${NC} ${GREEN}✓ $completed${NC} | ${RED}✗ $failed${NC} | ${YELLOW}⟳ $active${NC} active | ${GRAY}Time: ${mins}m ${secs}s${NC} $dots"
        else
            printf "\r  Status: [OK] $completed | [FAIL] $failed | [ACTIVE] $active | Time: ${mins}m ${secs}s $dots"
        fi
        
        # Show active job details - find currently active jobs (show all active jobs)
        local active_jobs=$(find "$TMPDIR" -name "job_*_status.txt" -type f -exec grep -l "STATUS=processing" {} \; 2>/dev/null)
        if [[ -n "$active_jobs" ]] && [[ $active -gt 0 ]]; then
            printf "\n"
            echo "$active_jobs" | while read -r status_file; do
                if [[ -f "$status_file" ]]; then
                    # Check if status file is fresh (modified within last 10 seconds)
                    local file_mod_time=$(stat -c %Y "$status_file" 2>/dev/null || echo "0")
                    local current_time=$(date +%s)
                    local file_age=$((current_time - file_mod_time))
                    local is_fresh=$([[ $file_age -le 10 ]] && echo "true" || echo "false")
                    
                    local job_id=$(grep "^JOB_ID=" "$status_file" 2>/dev/null | cut -d'=' -f2)
                    local srr=$(grep "^SRR=" "$status_file" 2>/dev/null | cut -d'=' -f2)
                    local current_file=$(grep "^CURRENT_FILE=" "$status_file" 2>/dev/null | cut -d'=' -f2)
                    local current_size=$(grep "^CURRENT_SIZE=" "$status_file" 2>/dev/null | cut -d'=' -f2)
                    local step=$(grep "^STEP=" "$status_file" 2>/dev/null | cut -d'=' -f2)
                    
                    if [[ -n "$job_id" && -n "$srr" ]]; then
                        if [[ -n "$current_file" && "$current_file" != "waiting..." ]]; then
                            # Only show current size if status file is fresh
                            if [[ "$is_fresh" == "true" ]]; then
                                if [[ "$USE_COLORS" == "true" ]]; then
                                    echo -e "  ${GRAY}Job $job_id:${NC} ${BOLD}$srr${NC} ${ARROW_SYMBOL} ${CYAN}$step${NC} ${ARROW_SYMBOL} ${YELLOW}$current_file${NC} (${GREEN}$current_size${NC})"
                                else
                                    echo "  Job $job_id: $srr -> $step -> $current_file ($current_size)"
                                fi
                            else
                                # Show stale data indicator when status file is old
                                if [[ "$USE_COLORS" == "true" ]]; then
                                    echo -e "  ${GRAY}Job $job_id:${NC} ${BOLD}$srr${NC} ${ARROW_SYMBOL} ${CYAN}$step${NC} ${ARROW_SYMBOL} ${YELLOW}$current_file${NC} (${GRAY}$current_size [${file_age}s ago]${NC})"
                                else
                                    echo "  Job $job_id: $srr -> $step -> $current_file ($current_size [${file_age}s ago])"
                                fi
                            fi
                        else
                            if [[ "$USE_COLORS" == "true" ]]; then
                                echo -e "  ${GRAY}Job $job_id:${NC} ${BOLD}$srr${NC} ${ARROW_SYMBOL} ${CYAN}$step${NC} ${ARROW_SYMBOL} ${YELLOW}starting...${NC}"
                            else
                                echo "  Job $job_id: $srr -> $step -> starting..."
                            fi
                        fi
                    fi
                fi
            done
        fi
        
        # Show recent activity from job logs
        if [[ $completed -gt $last_completed ]]; then
            printf "\n"
            local recent_logs=$(find "$TMPDIR" -name "job_*_success.log" -type f -newer "$TMPDIR/.progress_marker" 2>/dev/null || find "$TMPDIR" -name "job_*_success.log" -type f -mmin -1 2>/dev/null)
            if [[ -n "$recent_logs" ]]; then
                echo "$recent_logs" | while read -r log_file; do
                    if [[ -f "$log_file" ]]; then
                        local job_info=$(grep "SUCCESS:" "$log_file" 2>/dev/null | tail -1)
                        if [[ -n "$job_info" ]]; then
                            echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} $job_info"
                        fi
                    fi
                done
            fi
            last_completed=$completed
        fi
        
        sleep 2
    done
    
    # Final status
    local final_completed=$(find "$TMPDIR" -name "job_*_success.log" -type f 2>/dev/null | wc -l)
    local final_failed=$(find "$TMPDIR" -name "job_*_error.log" -type f -exec grep -l "FAILED:" {} \; 2>/dev/null | wc -l)
    local final_elapsed=$(($(date +%s) - start_time))
    local final_mins=$((final_elapsed / 60))
    local final_secs=$((final_elapsed % 60))
    
    printf "\r${CLEAR_LINE}"
    echo -e "${BOLD}Final Results:${NC} ${GREEN}✓ $final_completed${NC} completed, ${RED}✗ $final_failed${NC} failed"
    echo -e "${GRAY}Total time: ${final_mins}m ${final_secs}s${NC}"
    echo ""
    
    # Update progress marker for next time
    touch "$TMPDIR/.progress_marker" 2>/dev/null || true
}

# Initialize file-based counters for parallel processing consistency
initialize_parallel_counters() {
    rm -f "$TMPDIR/.successful_counter" "$TMPDIR/.failed_counter" "$TMPDIR/.processed_counter" 2>/dev/null
    rm -f "$TMPDIR/.successful_srrs_array" "$TMPDIR/.failed_srrs_array" 2>/dev/null
    echo "0" > "$TMPDIR/.successful_counter"
    echo "0" > "$TMPDIR/.failed_counter" 
    echo "0" > "$TMPDIR/.processed_counter"
}

# Function to process SRRs in parallel using GNU parallel
process_srrs_in_parallel() {
    local srr_type="$1"  # "aligned" or "nonaligned"
    local srr_array_name="$2"  # "ALIGNED_SRRS" or "NONALIGNED_SRRS"
    
    # Get the array reference
    local -n srr_array=$srr_array_name
    local srr_count=${#srr_array[@]}
    
    if [[ $srr_count -eq 0 ]]; then
        echo "No ${srr_type} SRRs to process"
        return 0
    fi
    
    echo -e "${CYAN}${GEAR_SYMBOL}${NC} Using parallel processing with ${BOLD}$PARALLEL_JOBS${NC} jobs..."
    
    # Create job input file for parallel processing
    local job_file="$TMPDIR/${srr_type}_jobs.txt"
    rm -f "$job_file"
    
    for ((i=0; i<${#srr_array[@]}; i++)); do
        echo "${srr_array[$i]} $srr_type $((i+1))" >> "$job_file"
    done
    
    # Run parallel processing with enhanced progress monitoring
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Starting parallel processing of ${srr_type} SRRs..."
    
    # Start parallel processing in background
    parallel --jobs "$PARALLEL_JOBS" --colsep ' ' process_srr_parallel :::: "$job_file" &
    local parallel_pid=$!
    
    # Show enhanced progress monitoring
    show_parallel_progress "$srr_type" "$srr_count" "$parallel_pid"
    
    # Wait for completion and check result
    wait "$parallel_pid"
    local parallel_exit_code=$?
    
    if [[ $parallel_exit_code -eq 0 ]]; then
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Parallel processing of ${srr_type} SRRs completed successfully"
    else
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Some ${srr_type} SRRs failed during parallel processing (exit code: $parallel_exit_code)"
    fi
    
    # Clean up temporary files
    rm -f "$job_file"
    # Clean up job status files for this batch
    rm -f "$TMPDIR/job_"*"_status.txt" 2>/dev/null || true
    
    return $parallel_exit_code
}

# Function to process SRRs sequentially as fallback
process_srrs_sequentially() {
    local srr_type="$1"  # "aligned" or "nonaligned"
    local srr_array_name="$2"  # "ALIGNED_SRRS" or "NONALIGNED_SRRS"
    
    # Get the array reference
    local -n srr_array=$srr_array_name
    local srr_count=${#srr_array[@]}
    
    if [[ $srr_count -eq 0 ]]; then
        echo "No ${srr_type} SRRs to process"
        return 0
    fi
    
    echo "Using sequential processing for ${srr_type} SRRs..."
    
    local processed_count=0
    for SRR in "${srr_array[@]}"; do
        ((TOTAL_PROCESSED++))
        ((processed_count++))
        
        if [[ "$srr_type" == "aligned" ]]; then
            echo -e "\n${BG_BLUE}${WHITE} PROCESSING ${NC} ${BOLD}$SRR${NC} ${GRAY}(aligned ${processed_count}/${srr_count}, total ${TOTAL_PROCESSED})${NC}"
            process_aligned_srr "$SRR" "$processed_count"
        else
            echo -e "\n${BG_YELLOW}${WHITE} PROCESSING ${NC} ${BOLD}$SRR${NC} ${GRAY}(non-aligned ${processed_count}/${srr_count}, total ${TOTAL_PROCESSED})${NC}"
            process_nonaligned_srr "$SRR" "$processed_count"
        fi
        
        echo -e "  ${BLUE}Progress:${NC} ${TOTAL_PROCESSED} processed - ${SUCCESSFUL} successful, ${FAILED} failed"
        echo ""
    done
}

# Master function to process SRRs with parallel/sequential logic
process_srr_batch() {
    local srr_type="$1"  # "aligned" or "nonaligned"
    local srr_array_name="$2"  # "ALIGNED_SRRS" or "NONALIGNED_SRRS"
    
    if [[ "$ENABLE_PARALLEL" == "true" ]]; then
        # Initialize parallel processing counters
        initialize_parallel_counters
        
        # Process in parallel
        process_srrs_in_parallel "$srr_type" "$srr_array_name"
        
        # Read back counters and update global variables
        local new_successful=$(cat "$TMPDIR/.successful_counter" 2>/dev/null || echo "0")
        local new_failed=$(cat "$TMPDIR/.failed_counter" 2>/dev/null || echo "0")
        local new_processed=$(cat "$TMPDIR/.processed_counter" 2>/dev/null || echo "0")
        
        # Update global counters
        SUCCESSFUL=$((SUCCESSFUL + new_successful))
        FAILED=$((FAILED + new_failed))
        TOTAL_PROCESSED=$((TOTAL_PROCESSED + new_processed))
        
        # Read back arrays (append to existing)
        if [[ -f "$TMPDIR/.successful_srrs_array" ]]; then
            mapfile -t new_successful_srrs < "$TMPDIR/.successful_srrs_array"
            SUCCESSFUL_SRRS+=("${new_successful_srrs[@]}")
        fi
        if [[ -f "$TMPDIR/.failed_srrs_array" ]]; then
            mapfile -t new_failed_srrs < "$TMPDIR/.failed_srrs_array"
            FAILED_SRRS+=("${new_failed_srrs[@]}")
        fi
        
        # Clean up counter files
        rm -f "$TMPDIR/.successful_counter" "$TMPDIR/.failed_counter" "$TMPDIR/.processed_counter"
        rm -f "$TMPDIR/.successful_srrs_array" "$TMPDIR/.failed_srrs_array"
    else
        # Process sequentially
        process_srrs_sequentially "$srr_type" "$srr_array_name"
    fi
}

# Export functions for parallel processing
export -f process_srr_parallel
export -f show_parallel_progress
export -f initialize_parallel_counters
export -f process_srrs_in_parallel
export -f process_srrs_sequentially
export -f process_srr_batch
