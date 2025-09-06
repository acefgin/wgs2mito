#!/bin/bash
# Process monitoring and debugging utilities for MT pipeline

# Global process tracking
declare -A ACTIVE_PROCESSES=()
declare -A PROCESS_START_TIMES=()
declare -A PROCESS_LOGS=()

# Logging functions with enhanced debugging
log_debug() {
    local level="$1"; shift
    local message="$*"
    local timestamp=$(date +'%F %T')
    echo "[$timestamp] [$level] $message" >&2
    
    # Also log to process-specific log if available
    if [[ -n "${CURRENT_SRR:-}" && -n "${PROCESS_LOGS[$CURRENT_SRR]:-}" ]]; then
        echo "[$timestamp] [$level] $message" >> "${PROCESS_LOGS[$CURRENT_SRR]}"
    fi
}

log_info() { log_debug "INFO" "$@"; }
log_warn() { log_debug "WARN" "$@"; }
log_error() { log_debug "ERROR" "$@"; }
log_critical() { log_debug "CRITICAL" "$@"; }

# Enhanced process tracking
register_process() {
    local srr="$1"
    local pid="$2"
    local command="$3"
    local log_file="$4"
    
    ACTIVE_PROCESSES["$srr"]="$pid"
    PROCESS_START_TIMES["$srr"]=$(date +%s)
    PROCESS_LOGS["$srr"]="$log_file"
    
    log_info "Registered process for $srr: PID=$pid, CMD=$command"
    
    # Create process status file for external monitoring
    local status_dir="/tmp/mt_pipeline_status"
    mkdir -p "$status_dir"
    echo "pid=$pid" > "$status_dir/${srr}.status"
    echo "start_time=$(date +%s)" >> "$status_dir/${srr}.status"
    echo "command=$command" >> "$status_dir/${srr}.status"
    echo "status=running" >> "$status_dir/${srr}.status"
    echo "log_file=$log_file" >> "$status_dir/${srr}.status"
}

unregister_process() {
    local srr="$1"
    local exit_code="$2"
    
    if [[ -n "${ACTIVE_PROCESSES[$srr]:-}" ]]; then
        local pid="${ACTIVE_PROCESSES[$srr]}"
        local start_time="${PROCESS_START_TIMES[$srr]}"
        local elapsed=$(($(date +%s) - start_time))
        
        log_info "Unregistered process for $srr: PID=$pid, Duration=${elapsed}s, ExitCode=$exit_code"
        
        unset ACTIVE_PROCESSES["$srr"]
        unset PROCESS_START_TIMES["$srr"]
        unset PROCESS_LOGS["$srr"]
        
        # Update status file
        local status_file="/tmp/mt_pipeline_status/${srr}.status"
        if [[ -f "$status_file" ]]; then
            echo "status=completed" >> "$status_file"
            echo "exit_code=$exit_code" >> "$status_file"
            echo "end_time=$(date +%s)" >> "$status_file"
            echo "duration=${elapsed}" >> "$status_file"
        fi
    fi
}

# Check if any critical processes are still running
check_active_processes() {
    local critical_processes=()
    
    for srr in "${!ACTIVE_PROCESSES[@]}"; do
        local pid="${ACTIVE_PROCESSES[$srr]}"
        if kill -0 "$pid" 2>/dev/null; then
            local elapsed=$(($(date +%s) - PROCESS_START_TIMES[$srr]))
            critical_processes+=("$srr:$pid:${elapsed}s")
            
            # Check if process is hung (running > 4 hours for large files)
            if [[ $elapsed -gt 14400 ]]; then
                log_warn "Process $srr (PID: $pid) has been running for ${elapsed}s - may be hung"
                
                # Check if it's actually doing work (check for file activity)
                local tmpdir=$(ps -p "$pid" -o args= | grep -o '\--temp [^ ]*' | cut -d' ' -f2)
                if [[ -n "$tmpdir" ]]; then
                    local recent_activity=$(find "$tmpdir" -name "*${srr}*" -mmin -10 2>/dev/null | wc -l)
                    if [[ $recent_activity -eq 0 ]]; then
                        log_error "Process $srr appears hung - no file activity in temp dir in last 10 minutes"
                    fi
                fi
            fi
        else
            log_warn "Process $srr (PID: $pid) is no longer running - removing from tracking"
            unregister_process "$srr" "unknown"
        fi
    done
    
    if [[ ${#critical_processes[@]} -gt 0 ]]; then
        log_info "Active critical processes: ${critical_processes[*]}"
        return 1
    else
        log_info "No active critical processes detected"
        return 0
    fi
}

# Enhanced resource monitoring
monitor_resources() {
    local nvme_path="$1"
    local warning_threshold_gb="${2:-50}"
    
    if [[ -n "$nvme_path" && -d "$nvme_path" ]]; then
        local available_gb=$(df -BG "$nvme_path" | tail -1 | awk '{print int($4)}')
        local used_gb=$(df -BG "$nvme_path" | tail -1 | awk '{print int($3)}')
        local total_gb=$(df -BG "$nvme_path" | tail -1 | awk '{print int($2)}')
        local usage_pct=$(( (used_gb * 100) / total_gb ))
        
        log_info "NVMe Usage: ${used_gb}GB/${total_gb}GB (${usage_pct}%), Available: ${available_gb}GB"
        
        if [[ $available_gb -lt $warning_threshold_gb ]]; then
            log_warn "LOW DISK SPACE WARNING: Only ${available_gb}GB available on NVMe storage"
            
            # List largest files/directories for debugging
            log_info "Largest items in NVMe storage:"
            du -h "$nvme_path"/* 2>/dev/null | sort -hr | head -5 | while read size path; do
                log_info "  $size: $path"
            done
        fi
        
        # Check for specific process temp directories
        local temp_usage=$(find "$nvme_path" -maxdepth 2 -name "*_tmp" -type d -exec du -sh {} \; 2>/dev/null | sort -hr)
        if [[ -n "$temp_usage" ]]; then
            log_info "Process temp directory usage:"
            echo "$temp_usage" | while read size path; do
                log_info "  $size: $path"
            done
        fi
    fi
    
    # Memory usage
    local mem_info=$(free -h | grep "Mem:")
    log_info "Memory usage: $mem_info"
    
    # Load average
    local load_avg=$(uptime | grep -o "load average:.*" | cut -d: -f2)
    log_info "Load average:$load_avg"
}

# Safe cleanup function that waits for processes
safe_cleanup() {
    local nvme_path="$1"
    local max_wait_seconds="${2:-1800}"  # 30 minutes default
    local force="${3:-false}"
    
    log_info "Starting safe cleanup of NVMe storage: $nvme_path"
    log_info "Max wait time: ${max_wait_seconds}s, Force: $force"
    
    # First, check for active processes
    local wait_count=0
    local check_interval=30
    
    while ! check_active_processes && [[ $wait_count -lt $max_wait_seconds ]]; do
        log_info "Waiting for active processes to complete... (${wait_count}/${max_wait_seconds}s)"
        
        # Show current process status
        for srr in "${!ACTIVE_PROCESSES[@]}"; do
            local pid="${ACTIVE_PROCESSES[$srr]}"
            local elapsed=$(($(date +%s) - PROCESS_START_TIMES[$srr]))
            local status="unknown"
            
            if kill -0 "$pid" 2>/dev/null; then
                # Try to determine what the process is doing
                local cmd_line=$(ps -p "$pid" -o cmd= 2>/dev/null || echo "process not found")
                if echo "$cmd_line" | grep -q "fasterq-dump"; then
                    status="extracting FASTQ"
                elif echo "$cmd_line" | grep -q "minimap2"; then
                    status="aligning reads"
                elif echo "$cmd_line" | grep -q "samtools"; then
                    status="processing BAM"
                else
                    status="running: $(echo "$cmd_line" | cut -c1-50)..."
                fi
            fi
            
            log_info "  $srr (PID: $pid): $status (${elapsed}s elapsed)"
        done
        
        # Monitor resources while waiting
        monitor_resources "$nvme_path"
        
        sleep $check_interval
        wait_count=$((wait_count + check_interval))
    done
    
    # Final check
    if ! check_active_processes; then
        if [[ "$force" == "true" ]]; then
            log_warn "FORCE CLEANUP: Terminating remaining processes"
            for srr in "${!ACTIVE_PROCESSES[@]}"; do
                local pid="${ACTIVE_PROCESSES[$srr]}"
                log_warn "Force killing process $srr (PID: $pid)"
                kill -TERM "$pid" 2>/dev/null || true
                sleep 5
                kill -KILL "$pid" 2>/dev/null || true
            done
        else
            log_error "Active processes still running after ${max_wait_seconds}s - ABORTING CLEANUP"
            log_error "Use force=true to terminate processes and cleanup anyway"
            return 1
        fi
    fi
    
    # Now safe to cleanup
    if [[ -n "$nvme_path" && -d "$nvme_path" ]]; then
        local size_before=$(du -sh "$nvme_path" 2>/dev/null | cut -f1 || echo "unknown")
        log_info "Cleaning up NVMe directory ($size_before): $nvme_path"
        
        # Clean up job-specific directories first
        find "$nvme_path" -maxdepth 1 -type d -name "*_tmp" -exec rm -rf {} + 2>/dev/null || true
        
        # Remove the entire directory
        rm -rf "$nvme_path" 2>/dev/null || true
        
        if [[ -d "$nvme_path" ]]; then
            log_error "Failed to completely remove $nvme_path"
            ls -la "$nvme_path" 2>/dev/null | head -10
            return 1
        else
            log_info "✓ Successfully cleaned up NVMe directory"
        fi
    fi
    
    # Clean up status tracking
    rm -rf "/tmp/mt_pipeline_status" 2>/dev/null || true
    
    return 0
}

# Progress monitoring for long-running processes
monitor_fasterq_progress() {
    local srr="$1"
    local temp_dir="$2"
    local log_file="$3"
    
    log_info "Starting progress monitoring for $srr in $temp_dir"
    
    while [[ -n "${ACTIVE_PROCESSES[$srr]:-}" ]]; do
        local pid="${ACTIVE_PROCESSES[$srr]}"
        
        # Check if process is still running
        if ! kill -0 "$pid" 2>/dev/null; then
            log_info "Process $srr completed or terminated"
            break
        fi
        
        # Check temp directory activity
        if [[ -d "$temp_dir" ]]; then
            local temp_size=$(du -sh "$temp_dir" 2>/dev/null | cut -f1 || echo "0")
            local file_count=$(find "$temp_dir" -type f 2>/dev/null | wc -l)
            log_info "[$srr] Progress: $temp_size used, $file_count files in temp directory"
            
            # Check for specific fasterq-dump temp files
            local fasterq_temps=$(find "$temp_dir" -name "fasterq.tmp*" 2>/dev/null | wc -l)
            if [[ $fasterq_temps -gt 0 ]]; then
                log_info "[$srr] fasterq-dump temp files: $fasterq_temps"
            fi
        fi
        
        # Check log file for recent activity
        if [[ -f "$log_file" ]]; then
            local recent_lines=$(tail -5 "$log_file" 2>/dev/null | grep "$(date +'%F')" | wc -l)
            if [[ $recent_lines -eq 0 ]]; then
                local last_log_time=$(tail -1 "$log_file" 2>/dev/null | grep -o '\[.*\]' | head -1 | tr -d '[]' || echo "unknown")
                log_warn "[$srr] No recent log activity (last: $last_log_time)"
            fi
        fi
        
        sleep 60  # Check every minute
    done
}

# Export functions for use in other scripts
export -f log_info log_warn log_error log_critical
export -f register_process unregister_process check_active_processes
export -f monitor_resources safe_cleanup monitor_fasterq_progress
