#!/usr/bin/env bash
# Logging and Monitoring Utilities Module
# Handles all logging, progress monitoring, and status tracking

# Unified logging function
_log() {
    local level="$1" message="$2" index="${3:-}" 
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    local prefix="$([[ -n "$index" ]] && echo "${GRAY}[${index}]${NC} " || echo "")"
    
    case "$level" in
        "ERROR") echo -e "${prefix}${BRIGHT_RED}${ERROR_SYMBOL}${NC} ${RED}ERROR${NC} ${GRAY}[$timestamp]${NC} $message" | tee -a "$ERROR_LOG" ;;
        "SUCCESS") echo -e "${prefix}${BRIGHT_GREEN}${SUCCESS_SYMBOL}${NC} ${GREEN}SUCCESS${NC} ${GRAY}[$timestamp]${NC} $message" ;;
        "INFO") echo -e "${prefix}${BRIGHT_BLUE}${INFO_SYMBOL}${NC} ${BLUE}INFO${NC} ${GRAY}[$timestamp]${NC} $message" ;;
        "WARNING") echo -e "${prefix}${BRIGHT_YELLOW}${WARNING_SYMBOL}${NC} ${YELLOW}WARNING${NC} ${GRAY}[$timestamp]${NC} $message" ;;
    esac
}

# Specialized logging functions for backward compatibility
log_error() { 
    local srr="$1" step="$2" error_msg="$3" index="${4:-}"
    _log "ERROR" "${BOLD}$srr${NC} ${ARROW_SYMBOL} ${YELLOW}$step${NC}: $error_msg" "$index"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] ERROR [$index] $srr - $step: $error_msg" >> "$ERROR_LOG"
}

log_success() { 
    local srr="$1" step="$2" index="${3:-}"
    _log "SUCCESS" "${BOLD}$srr${NC} ${ARROW_SYMBOL} ${CYAN}$step${NC}" "$index"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] SUCCESS [$index] $srr - $step" >> "$SUCCESS_LOG"
}

log_info() { _log "INFO" "$1" "${2:-}"; }
log_warning() { _log "WARNING" "$1" "${2:-}"; }

# Initialize log files
initialize_logs() {
    echo "Processing started at $(date)" > "$ERROR_LOG"
    echo "Processing started at $(date)" > "$SUCCESS_LOG"
    if [[ "$ENABLE_ALIGNMENT_MODE" == "true" ]]; then
        echo "Using ALIGNMENT-BASED mitochondrial sequence extraction pipeline (DEFAULT):" >> "$SUCCESS_LOG"
        echo "  - Alignment mode: $ALIGNMENT_MODE (adaptive = sam-dump + realign, streaming = direct align)" >> "$SUCCESS_LOG"
        echo "  - Preferred aligner: $PREFERRED_ALIGNER (optimized for accuracy and subspecies detection)" >> "$SUCCESS_LOG"
        echo "  - Subspecies reference: $SUBSPECIES_REF (auto-detection for improved alignment)" >> "$SUCCESS_LOG"
        echo "  - Pipeline: fasterq-dump -> align to subspecies reference -> extract MT reads" >> "$SUCCESS_LOG"
        echo "  - Fallback: sam-dump --aligned-region + realignment if SRA alignments available" >> "$SUCCESS_LOG"
        echo "  - Output: High-quality aligned BAM files + variant-ready sequences" >> "$SUCCESS_LOG"
    else
        echo "Using alignment-free mitochondrial sequence extraction pipeline (FALLBACK):" >> "$SUCCESS_LOG"
        echo "  - Try sam-dump --aligned-region if SRA alignments available (preserves original alignments)" >> "$SUCCESS_LOG"
        echo "  - Fallback to streaming fasterq-dump for FASTA extraction (no local cache)" >> "$SUCCESS_LOG"
        echo "  - Creates BAM files for pipeline compatibility, no VCF files (alignment-free)" >> "$SUCCESS_LOG"
    fi
    echo "  - Output: {SRR}_mito_sequences.fasta for all mitochondrial sequences" >> "$SUCCESS_LOG"
    echo "  - AWS S3 optimization from: https://registry.opendata.aws/ncbi-sra/" >> "$SUCCESS_LOG"
}

# Helper functions for monitoring
_get_file_size() {
    local file="$1"
    if [[ -f "$file" ]]; then
        # Linux stat command (prefer this for consistency)
        stat -c%s "$file" 2>/dev/null || stat -f%z "$file" 2>/dev/null || echo "0"
    else
        echo "0"
    fi
}

_get_human_size() {
    local file="$1"
    if [[ -f "$file" ]]; then
        ls -lh "$file" 2>/dev/null | awk '{print $5}' || echo "0"
    else
        echo "0"
    fi
}

_update_parallel_status() {
    local file="$1" human_size="$2" current_time="$3" last_status_update="$4"
    # Update every 5 seconds for better visibility during long operations
    if [[ $((current_time - last_status_update)) -ge 5 ]]; then
        update_job_status "CURRENT_FILE" "$(basename "$file")"
        update_job_status "CURRENT_SIZE" "$human_size"
        update_job_status "LAST_UPDATE" "$current_time"
        echo "$current_time"
    else
        echo "$last_status_update"
    fi
}

_update_sequential_display() {
    local human_size="$1" stall_count="$2" stall_seconds="$3"
    if [[ "$stall_count" -gt $((60 / PROGRESS_UPDATE_INTERVAL)) ]]; then
        printf "\r${CLEAR_LINE}  ${BLUE}Progress:${NC} ${YELLOW}%s${NC} ${YELLOW}⚠${NC} (stalled %ds)" "$human_size" "$stall_seconds"
    else
        printf "\r${CLEAR_LINE}  ${BLUE}Progress:${NC} ${GREEN}%s${NC} ${GREEN}✓${NC} (growing)" "$human_size"
    fi
}

_finalize_monitoring() {
    local file="$1" process_exit_code="$2" progress_prefix="$3" progress_log="$4" has_job_status_file="$5"
    local final_size=$(_get_human_size "$file")
    
    # Log final status
    if [[ -f "$file" ]]; then
        local status=$([ "$process_exit_code" -eq 0 ] && echo "Complete: $final_size ✓" || echo "Failed: $final_size ✗")
        echo "[$(date '+%H:%M:%S')] ${progress_prefix}$status" >> "$progress_log"
        
        # Terminal update for sequential mode
        if [[ "$has_job_status_file" == false && "$USE_COLORS" == "true" ]]; then
            local symbol=$([ "$process_exit_code" -eq 0 ] && echo "${GREEN}✓${NC}" || echo "${RED}✗${NC}")
            printf "\r${CLEAR_LINE}  ${BLUE}Progress:${NC} %s %s\n" "$final_size" "$symbol"
        fi
    else
        echo "[$(date '+%H:%M:%S')] ${progress_prefix}Failed: No output file created ✗" >> "$progress_log"
        [[ "$has_job_status_file" == false && "$USE_COLORS" == "true" ]] && 
            printf "\r${CLEAR_LINE}  ${BLUE}Progress:${NC} ${RED}No output file${NC} ${RED}✗${NC}\n"
    fi
    
    # Copy log and cleanup
    [[ -n "${JOB_LOG:-}" ]] && cat "$progress_log" >> "$JOB_LOG" 2>/dev/null || true
    rm -f "$progress_log" 2>/dev/null || true
}

# Function to monitor file growth with unified progress tracking
monitor_progress() {
    local file="$1" pid="$2" description="$3" srr_index="${4:-}"
    local progress_prefix="$([[ -n "$srr_index" ]] && echo "${GRAY}[Job ${srr_index}]${NC} " || echo "")"
    local progress_log="${TMPDIR}/progress_${pid}_${RANDOM}.log"
    local has_job_status_file=false
    
    # Check if we're in parallel context
    [[ -n "${JOB_STATUS_FILE:-}" && -f "${JOB_STATUS_FILE:-}" ]] && has_job_status_file=true
    
    # Initialize monitoring
    echo "[$(date '+%H:%M:%S')] ${progress_prefix}Starting monitoring: $description" >> "$progress_log"
    echo "[DEBUG] monitor_progress: file=$file, pid=$pid, has_job_status_file=$has_job_status_file" >> "$progress_log"
    echo "[DEBUG] monitor_progress: JOB_STATUS_FILE=${JOB_STATUS_FILE:-unset}" >> "$progress_log"
    
    if [[ "$has_job_status_file" == true ]]; then
        echo "[INFO] monitor_progress: Using parallel mode with job status file" >> "$progress_log"
    else
        echo "[INFO] monitor_progress: Using sequential mode with terminal display" >> "$progress_log"
        echo -e "  ${progress_prefix}${BLUE}${GEAR_SYMBOL}${NC} Monitoring progress for: ${CYAN}$description${NC}"
        [[ "$USE_COLORS" == "true" ]] && printf "  ${BLUE}Progress:${NC} Waiting for file... " || printf "  Progress: Waiting for file... "
    fi
    
    # Main monitoring loop
    local last_size=0 stall_count=0 last_update=0 last_status_update=0
    local start_time=$(date +%s)
    
    while kill -0 "$pid" 2>/dev/null; do
        local current_time=$(date +%s)
        
        if [[ -f "$file" ]]; then
            local current_size=$(_get_file_size "$file")
            local human_size=$(_get_human_size "$file")
            
            # Debug logging for first few iterations
            if [[ $((current_time - start_time)) -le 30 ]]; then
                echo "[DEBUG] monitor_progress: file exists, current_size=$current_size, human_size=$human_size, last_size=$last_size" >> "$progress_log"
            fi
            
            # Update job status for parallel mode
            [[ "$has_job_status_file" == true ]] && last_status_update=$(_update_parallel_status "$file" "$human_size" "$current_time" "$last_status_update")
            
            if [[ "$current_size" -gt "$last_size" ]]; then
                # Log progress changes every 10 seconds for balanced logging frequency
                if [[ $((current_time - last_update)) -ge 10 ]]; then
                    echo "[$(date '+%H:%M:%S')] ${progress_prefix}Progress: $human_size (growing)" >> "$progress_log"
                    last_update=$current_time
                fi
                # Update terminal for sequential mode
                [[ "$has_job_status_file" == false && "$USE_COLORS" == "true" ]] && _update_sequential_display "$human_size" 0 0
                last_size="$current_size"
                stall_count=0
            else
                ((stall_count++))
                local stall_seconds=$((stall_count * PROGRESS_UPDATE_INTERVAL))
                # Log stall warnings
                [[ "$stall_count" -gt $((60 / PROGRESS_UPDATE_INTERVAL)) && $((stall_seconds % 60)) -eq 0 ]] && 
                    echo "[$(date '+%H:%M:%S')] ${progress_prefix}Warning: Stalled for ${stall_seconds}s at $human_size" >> "$progress_log"
                # Update terminal for sequential mode
                [[ "$has_job_status_file" == false && "$USE_COLORS" == "true" ]] && _update_sequential_display "$human_size" "$stall_count" "$stall_seconds"
            fi
        else
            # File not created yet
            if [[ $((current_time - start_time)) -le 30 ]]; then
                echo "[DEBUG] monitor_progress: file does not exist yet: $file" >> "$progress_log"
            fi
            [[ "$has_job_status_file" == true ]] && { update_job_status "CURRENT_FILE" "waiting..."; update_job_status "CURRENT_SIZE" "0"; }
            [[ "$has_job_status_file" == false && "$USE_COLORS" == "true" ]] && printf "\r${CLEAR_LINE}  ${BLUE}Progress:${NC} ${YELLOW}Waiting for file...${NC} ${YELLOW}●${NC}"
        fi
        sleep "$PROGRESS_UPDATE_INTERVAL"
    done
    
    # Wait for process completion and finalize
    wait "$pid"
    local process_exit_code=$?
    _finalize_monitoring "$file" "$process_exit_code" "$progress_prefix" "$progress_log" "$has_job_status_file"
    return $process_exit_code
}

# Thread-safe counter increment function
atomic_increment() {
    local counter_name="$1"
    local increment="${2:-1}"
    
    # Use file-based locking for thread safety
    local lock_file="$TMPDIR/.${counter_name}_lock"
    local counter_file="$TMPDIR/.${counter_name}_counter"
    
    # Create lock file and wait if locked
    while ! (set -C; echo $$ > "$lock_file") 2>/dev/null; do
        sleep 0.1
    done
    
    # Read current value, increment, and write back
    local current_value=$(cat "$counter_file" 2>/dev/null || echo "0")
    local new_value=$((current_value + increment))
    echo "$new_value" > "$counter_file"
    
    # Release lock
    rm -f "$lock_file"
    
    echo "$new_value"
}

# Thread-safe array append function
atomic_append() {
    local array_name="$1"
    local value="$2"
    local array_file="$TMPDIR/.${array_name}_array"
    
    # Use file-based locking
    local lock_file="$TMPDIR/.${array_name}_lock"
    
    while ! (set -C; echo $$ > "$lock_file") 2>/dev/null; do
        sleep 0.1
    done
    
    echo "$value" >> "$array_file"
    rm -f "$lock_file"
}

# Function to update job status with current file information
update_job_status() {
    local key="$1"
    local value="$2"
    
    # Only update if we have a job status file
    if [[ -n "${JOB_STATUS_FILE:-}" ]] && [[ -f "$JOB_STATUS_FILE" ]]; then
        # Use sed to update the specific key
        if grep -q "^${key}=" "$JOB_STATUS_FILE"; then
            sed -i "s|^${key}=.*|${key}=${value}|" "$JOB_STATUS_FILE"
        else
            echo "${key}=${value}" >> "$JOB_STATUS_FILE"
        fi
        # Debug logging for CURRENT_SIZE updates
        if [[ "$key" == "CURRENT_SIZE" && -n "${JOB_LOG:-}" ]]; then
            echo "[DEBUG] update_job_status: Updated $key=$value in $JOB_STATUS_FILE" >> "${JOB_LOG}"
        fi
    else
        # Debug logging when job status file is not available
        if [[ "$key" == "CURRENT_SIZE" && -n "${JOB_LOG:-}" ]]; then
            echo "[DEBUG] update_job_status: Cannot update $key=$value - JOB_STATUS_FILE=${JOB_STATUS_FILE:-unset}" >> "${JOB_LOG}"
        fi
    fi
}

# Enhanced function to monitor file-based operations with progress tracking
monitor_operation_with_file() {
    local operation_name="$1"
    local output_file="$2"
    local pid="$3"
    local estimated_duration="${4:-300}"  # Default 5 minutes
    
    update_job_status "CURRENT_FILE" "$(basename "$output_file")"
    update_job_status "CURRENT_SIZE" "0"
    
    local start_time=$(date +%s)
    local last_update=$start_time
    
    while kill -0 "$pid" 2>/dev/null; do
        sleep 2
        local current_time=$(date +%s)
        local elapsed=$((current_time - start_time))
        
        if [[ -f "$output_file" ]]; then
            local file_size=$(_get_human_size "$output_file")
            last_update=$(_update_parallel_status "$output_file" "$file_size" "$current_time" "$last_update")
            
            # Update progress percentage based on elapsed time vs estimated duration
            local progress_pct=$((elapsed * 100 / estimated_duration))
            [[ $progress_pct -gt 95 ]] && progress_pct=95  # Cap at 95% until completion
            update_job_status "PROGRESS_PCT" "$progress_pct"
        fi
    done
    
    # Final update
    if [[ -f "$output_file" ]]; then
        local final_size=$(_get_human_size "$output_file")
        update_job_status "CURRENT_SIZE" "$final_size"
    fi
}

# Finalize logs at end of processing
finalize_logs() {
    local total_processed="$1" successful="$2" failed="$3"
    
    # Final log entries
    echo "Processing completed at $(date)" >> "$ERROR_LOG"
    echo "Processing completed at $(date)" >> "$SUCCESS_LOG"
    echo "SUMMARY: $successful successful, $failed failed out of $total_processed total" >> "$ERROR_LOG"
    echo "SUMMARY: $successful successful, $failed failed out of $total_processed total" >> "$SUCCESS_LOG"
}

# Export functions for use in other modules
export -f _log
export -f log_error
export -f log_success
export -f log_info
export -f log_warning
export -f initialize_logs
export -f monitor_progress
export -f atomic_increment
export -f atomic_append
export -f update_job_status
export -f monitor_operation_with_file
export -f finalize_logs

# Export helper functions for parallel processing
export -f _get_file_size
export -f _get_human_size  
export -f _update_parallel_status
export -f _finalize_monitoring
