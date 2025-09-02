#!/usr/bin/env bash
# Parallel Processing and Monitoring Module
# Handles parallel job execution, monitoring, and coordination
# Enhanced with robust resource management and improved worker dispatch

# Unified parallel worker function using the robust process_one_srr pattern
process_srr_parallel() {
    local srr="$1"
    local srr_type="$2"  # "aligned" or "nonaligned"
    local job_id="$3"
    
    # Create a specific debug log file for this job
    local debug_log="$TMPDIR/${srr}_${srr_type}_debug.log"
    
    # Initialize job status file for enhanced progress tracking
    export JOB_STATUS_FILE="$TMPDIR/job_${job_id}_status.txt"
    export JOB_LOG="$debug_log"
    
    # Initialize status file with job metadata
    cat > "$JOB_STATUS_FILE" << EOF
JOB_ID=$job_id
SRR=$srr
STATUS=processing
STEP=initializing
CURRENT_FILE=waiting...
CURRENT_SIZE=0
PROGRESS_PCT=0
START_TIME=$(date +%s)
LAST_UPDATE=$(date +%s)
EOF
    
    echo "[JOB $job_id] Starting processing of $srr ($srr_type) at $(date)" | tee -a "$debug_log"
    echo "[JOB $job_id] Debug log: $debug_log" | tee -a "$debug_log"
    echo "[JOB $job_id] Status file: $JOB_STATUS_FILE" | tee -a "$debug_log"
    
    # Use the robust process_one_srr function with proper exit code handling
    local temp_output
    temp_output=$(mktemp)
    
    # Run process_one_srr and capture both output and exit code
    set -o pipefail
    process_one_srr "$srr" "$THREADS_PER_JOB" "$srr_type" 2>&1 | tee "$temp_output"
    local process_exit_code=${PIPESTATUS[0]}
    set +o pipefail
    
    # Append output to debug log
    cat "$temp_output" >> "$debug_log"
    rm -f "$temp_output"
    
    if [[ $process_exit_code -eq 0 ]]; then
        # Update job status to completed
        update_job_status "STATUS" "completed"
        update_job_status "STEP" "finished"
        update_job_status "PROGRESS_PCT" "100"
        update_job_status "END_TIME" "$(date +%s)"
        
        atomic_increment "successful" 1
        atomic_append "successful_srrs" "$srr"
        echo "[JOB $job_id] SUCCESS: $srr completed at $(date)" | tee -a "$debug_log"
        
        # Create success marker for monitoring
        echo "SUCCESS: $srr completed at $(date)" > "$TMPDIR/job_${job_id}_success.log"
        return 0
    else
        # Update job status to failed
        update_job_status "STATUS" "failed"
        update_job_status "STEP" "error"
        update_job_status "END_TIME" "$(date +%s)"
        
        atomic_increment "failed" 1
        atomic_append "failed_srrs" "$srr"
        echo "[JOB $job_id] FAILED: $srr with exit code $process_exit_code at $(date)" | tee -a "$debug_log"
        
        # Create error marker for monitoring
        echo "FAILED: $srr with exit code $process_exit_code at $(date)" > "$TMPDIR/job_${job_id}_error.log"
        return $process_exit_code
    fi
}

# Legacy parallel worker function (DEPRECATED - kept for reference only)
process_srr_parallel_legacy() {
    # DEPRECATED: This function is kept for reference only
    # All processing now uses the unified process_one_srr function
    echo "ERROR: Legacy function process_srr_parallel_legacy called. Use process_srr_parallel instead."
    return 1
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
        
        # Count output files for additional progress visibility
        local output_files=$(find "$OUTDIR/mito_fasta" -name "*_mito_sequences.fasta" -type f 2>/dev/null | wc -l)
        
        # Update progress display every 10 seconds with timestamp validation for accuracy
        dots_count=$(((dots_count + 1) % 4))
        local dots=$(printf "%.*s" $dots_count "...")
        
        if [[ "$USE_COLORS" == "true" ]]; then
            printf "\r${CLEAR_LINE}${BLUE}Status:${NC} ${GREEN}✓ $completed${NC} | ${RED}✗ $failed${NC} | ${YELLOW}⟳ $active${NC} active | ${GRAY}Time: ${mins}m ${secs}s${NC} | ${CYAN}Output files: $output_files${NC} $dots"
        else
            printf "\r  Status: [OK] $completed | [FAIL] $failed | [ACTIVE] $active | Time: ${mins}m ${secs}s | Output files: $output_files $dots"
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
                    local progress_pct=$(grep "^PROGRESS_PCT=" "$status_file" 2>/dev/null | cut -d'=' -f2)
                    local start_time=$(grep "^START_TIME=" "$status_file" 2>/dev/null | cut -d'=' -f2)
                    
                    # Calculate job runtime
                    local job_runtime=""
                    if [[ -n "$start_time" ]]; then
                        local job_elapsed=$((current_time - start_time))
                        local job_mins=$((job_elapsed / 60))
                        local job_secs=$((job_elapsed % 60))
                        job_runtime="${job_mins}m${job_secs}s"
                    fi
                    
                    if [[ -n "$job_id" && -n "$srr" ]]; then
                        if [[ -n "$current_file" && "$current_file" != "waiting..." ]]; then
                            # Only show current size if status file is fresh
                            if [[ "$is_fresh" == "true" ]]; then
                                if [[ "$USE_COLORS" == "true" ]]; then
                                    local progress_indicator=""
                                    [[ -n "$progress_pct" && "$progress_pct" != "0" ]] && progress_indicator=" (${progress_pct}%)"
                                    echo -e "  ${GRAY}Job $job_id:${NC} ${BOLD}$srr${NC} ${ARROW_SYMBOL} ${CYAN}$step${NC}${progress_indicator} ${ARROW_SYMBOL} ${YELLOW}$current_file${NC} ${GREEN}$current_size${NC} ${GRAY}[$job_runtime]${NC}"
                                else
                                    echo "  Job $job_id: $srr -> $step ($progress_pct%) -> $current_file ($current_size) [$job_runtime]"
                                fi
                            else
                                # Show stale data indicator when status file is old
                                if [[ "$USE_COLORS" == "true" ]]; then
                                    echo -e "  ${GRAY}Job $job_id:${NC} ${BOLD}$srr${NC} ${ARROW_SYMBOL} ${CYAN}$step${NC} ${ARROW_SYMBOL} ${YELLOW}$current_file${NC} ${GRAY}$current_size [stale ${file_age}s]${NC}"
                                else
                                    echo "  Job $job_id: $srr -> $step -> $current_file ($current_size [stale ${file_age}s])"
                                fi
                            fi
                        else
                            if [[ "$USE_COLORS" == "true" ]]; then
                                echo -e "  ${GRAY}Job $job_id:${NC} ${BOLD}$srr${NC} ${ARROW_SYMBOL} ${CYAN}$step${NC} ${GRAY}[$job_runtime]${NC}"
                            else
                                echo "  Job $job_id: $srr -> $step [$job_runtime]"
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
        
        sleep 10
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

# Enhanced parallel processing function with robust resource management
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
    
    # Calculate optimal parallel jobs based on resources
    local total_cores
    total_cores=$(nproc)
    local optimal_jobs
    optimal_jobs=$(( (total_cores > 2 ? total_cores - 2 : total_cores) / THREADS_PER_JOB ))
    [[ $optimal_jobs -lt 1 ]] && optimal_jobs=1
    
    # Use the smaller of configured PARALLEL_JOBS or calculated optimal
    local actual_jobs
    actual_jobs=$([[ $PARALLEL_JOBS -lt $optimal_jobs ]] && echo "$PARALLEL_JOBS" || echo "$optimal_jobs")
    
    echo -e "${CYAN}${GEAR_SYMBOL}${NC} Cores: $total_cores; threads/job: $THREADS_PER_JOB; parallel jobs: $actual_jobs"
    echo -e "${CYAN}${GEAR_SYMBOL}${NC} Using robust parallel processing for ${BOLD}$srr_count${NC} ${srr_type} SRRs..."
    
    # Create job input file for parallel processing
    local job_file="$TMPDIR/${srr_type}_jobs.txt"
    rm -f "$job_file"
    
    for ((i=0; i<${#srr_array[@]}; i++)); do
        echo "${srr_array[$i]} $srr_type $((i+1))" >> "$job_file"
    done
    
    # Run parallel processing with enhanced monitoring
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Starting robust parallel processing of ${srr_type} SRRs..."
    
    # Choose between GNU parallel and xargs based on availability
    if command -v parallel >/dev/null 2>&1; then
        echo "[parallel] Using GNU parallel for optimal job dispatch"
        # Start parallel processing in background with container-safe options
        # Disable TTY and interactive features for container environment
        PARALLEL_SHELL=/bin/bash \
        parallel --jobs "$actual_jobs" --colsep ' ' --joblog "$TMPDIR/parallel_${srr_type}.log" \
            --no-notice \
            'process_srr_parallel {}' :::: "$job_file" </dev/null &
        local parallel_pid=$!
    else
        echo "[parallel] GNU parallel not found; using xargs -P $actual_jobs"
        # Fallback to xargs with container-safe options
        xargs -a "$job_file" -n1 -P "$actual_jobs" -I{} \
            bash -c 'set -a; process_srr_parallel {} > "$TMPDIR/{}_$$.log" 2>&1' </dev/null &
        local parallel_pid=$!
    fi
    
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
    # Keep parallel log for debugging but clean up individual job logs
    find "$TMPDIR" -name "*_[0-9]*.log" -type f -delete 2>/dev/null || true
    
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
