#!/bin/bash
# Pipeline Health Monitor - Real-time monitoring and alerting for MT pipeline

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MONITOR_LOG="pipeline_health_$(date +%Y%m%d_%H%M%S).log"
ALERT_THRESHOLD_MINUTES=60
HUNG_PROCESS_THRESHOLD_MINUTES=120
DISK_WARNING_THRESHOLD_GB=100

# Colors for output
RED='\033[0;31m'
YELLOW='\033[1;33m'
GREEN='\033[0;32m'
BLUE='\033[0;34m'
NC='\033[0m'

log_monitor() {
    local level="$1"; shift
    local message="$*"
    local timestamp=$(date +'%F %T')
    echo -e "[$timestamp] [$level] $message" | tee -a "$MONITOR_LOG"
}

log_info() { log_monitor "${BLUE}INFO${NC}" "$@"; }
log_warn() { log_monitor "${YELLOW}WARN${NC}" "$@"; }
log_error() { log_monitor "${RED}ERROR${NC}" "$@"; }
log_success() { log_monitor "${GREEN}SUCCESS${NC}" "$@"; }

# Function to check pipeline processes
check_pipeline_processes() {
    local status_dir="/tmp/mt_pipeline_status"
    local issues_found=false
    
    if [[ ! -d "$status_dir" ]]; then
        log_info "No active pipeline processes detected"
        return 0
    fi
    
    log_info "Checking active pipeline processes..."
    
    for status_file in "$status_dir"/*.status; do
        [[ -f "$status_file" ]] || continue
        
        local srr=$(basename "$status_file" .status)
        local pid="" start_time="" status="" command="" log_file=""
        
        # Read status file
        while IFS='=' read -r key value; do
            case "$key" in
                pid) pid="$value" ;;
                start_time) start_time="$value" ;;
                status) status="$value" ;;
                command) command="$value" ;;
                log_file) log_file="$value" ;;
            esac
        done < "$status_file"
        
        if [[ -n "$pid" ]]; then
            local current_time=$(date +%s)
            local elapsed=$(( current_time - start_time ))
            local elapsed_minutes=$(( elapsed / 60 ))
            
            # Check if process is still running
            if kill -0 "$pid" 2>/dev/null; then
                log_info "  $srr (PID: $pid): Running for ${elapsed_minutes}m"
                
                # Check for hung processes
                if [[ $elapsed_minutes -gt $HUNG_PROCESS_THRESHOLD_MINUTES ]]; then
                    log_warn "  $srr: Process may be hung (${elapsed_minutes}m > ${HUNG_PROCESS_THRESHOLD_MINUTES}m threshold)"
                    issues_found=true
                    
                    # Check for recent activity in log file
                    if [[ -f "$log_file" ]]; then
                        local recent_activity=$(find "$log_file" -mmin -30 2>/dev/null)
                        if [[ -z "$recent_activity" ]]; then
                            log_error "  $srr: No log activity in last 30 minutes - likely hung"
                        fi
                    fi
                fi
                
                # Check what the process is doing
                local process_cmd=$(ps -p "$pid" -o cmd= 2>/dev/null | cut -c1-80 || echo "unknown")
                if echo "$process_cmd" | grep -q "fasterq-dump"; then
                    log_info "  $srr: Currently extracting FASTQ data"
                elif echo "$process_cmd" | grep -q "minimap2"; then
                    log_info "  $srr: Currently aligning reads"
                elif echo "$process_cmd" | grep -q "samtools"; then
                    log_info "  $srr: Currently processing alignment data"
                fi
                
            else
                log_warn "  $srr: Process no longer running (PID $pid not found)"
                # Clean up stale status file
                rm -f "$status_file"
            fi
        fi
    done
    
    return $([ "$issues_found" = true ] && echo 1 || echo 0)
}

# Function to check system resources
check_system_resources() {
    local issues_found=false
    
    log_info "Checking system resources..."
    
    # Memory check
    local mem_info=$(free -h | grep "Mem:")
    local mem_used_pct=$(free | grep "Mem:" | awk '{printf("%.1f"), $3/$2 * 100.0}')
    log_info "  Memory: $mem_info (${mem_used_pct}% used)"
    
    if (( $(echo "$mem_used_pct > 90" | bc -l) )); then
        log_warn "  High memory usage: ${mem_used_pct}%"
        issues_found=true
    fi
    
    # Disk space check
    for mount_point in "/mnt/data" "/tmp" "/"; do
        if [[ -d "$mount_point" ]]; then
            local disk_info=$(df -h "$mount_point" | tail -1)
            local available_gb=$(df -BG "$mount_point" | tail -1 | awk '{print int($4)}')
            log_info "  Disk $mount_point: $disk_info"
            
            if [[ $available_gb -lt $DISK_WARNING_THRESHOLD_GB ]]; then
                log_warn "  Low disk space on $mount_point: ${available_gb}GB available"
                issues_found=true
                
                # Show largest directories/files for debugging
                log_info "  Largest items in $mount_point:"
                du -h "$mount_point"/* 2>/dev/null | sort -hr | head -5 | while read size path; do
                    log_info "    $size: $path"
                done
            fi
        fi
    done
    
    # Load average check
    local load_avg=$(uptime | grep -o "load average: [0-9.,]*" | cut -d: -f2 | xargs)
    local load_1min=$(echo "$load_avg" | cut -d, -f1 | xargs)
    log_info "  Load average: $load_avg"
    
    # Check if load is very high (> 16 for 8-core system)
    if (( $(echo "$load_1min > 16" | bc -l) )); then
        log_warn "  High system load: $load_1min"
        issues_found=true
    fi
    
    return $([ "$issues_found" = true ] && echo 1 || echo 0)
}

# Function to check for common pipeline issues
check_pipeline_issues() {
    local issues_found=false
    
    log_info "Checking for common pipeline issues..."
    
    # Check for excessive temp files
    for temp_dir in "/tmp" "/mnt/data"; do
        if [[ -d "$temp_dir" ]]; then
            local temp_files=$(find "$temp_dir" -name "fasterq.tmp*" -o -name "*_tmp" -type d 2>/dev/null | wc -l)
            if [[ $temp_files -gt 10 ]]; then
                log_warn "  Many temporary files/directories in $temp_dir: $temp_files"
                issues_found=true
            fi
        fi
    done
    
    # Check for stuck processes
    local stuck_processes=$(ps aux | grep -E "(fasterq-dump|sam-dump)" | grep -v grep | wc -l)
    if [[ $stuck_processes -gt 8 ]]; then  # More processes than expected
        log_warn "  Many SRA toolkit processes running: $stuck_processes"
        issues_found=true
    fi
    
    # Check for old log files that might indicate stalled processes
    local old_logs=$(find . -name "*.log" -mmin +180 -type f 2>/dev/null | wc -l)
    if [[ $old_logs -gt 5 ]]; then
        log_warn "  Many old log files (>3h): $old_logs - may indicate stalled processes"
        issues_found=true
    fi
    
    return $([ "$issues_found" = true ] && echo 1 || echo 0)
}

# Function to generate health report
generate_health_report() {
    log_info "=== PIPELINE HEALTH REPORT ==="
    
    local overall_status="HEALTHY"
    
    if ! check_pipeline_processes; then
        overall_status="WARNING"
    fi
    
    if ! check_system_resources; then
        overall_status="WARNING"
    fi
    
    if ! check_pipeline_issues; then
        overall_status="WARNING"
    fi
    
    case "$overall_status" in
        "HEALTHY")
            log_success "Overall Status: $overall_status - No issues detected"
            ;;
        "WARNING")
            log_warn "Overall Status: $overall_status - Some issues detected, monitoring recommended"
            ;;
        "CRITICAL")
            log_error "Overall Status: $overall_status - Critical issues detected, intervention required"
            ;;
    esac
    
    log_info "=== END HEALTH REPORT ==="
    return 0
}

# Function to run continuous monitoring
run_continuous_monitoring() {
    local interval_seconds="${1:-300}"  # 5 minutes default
    
    log_info "Starting continuous pipeline health monitoring (interval: ${interval_seconds}s)"
    log_info "Monitor log: $MONITOR_LOG"
    log_info "Press Ctrl+C to stop monitoring"
    
    while true; do
        generate_health_report
        echo ""
        sleep "$interval_seconds"
    done
}

# Function to show usage
show_usage() {
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Options:"
    echo "  --once              Run health check once and exit"
    echo "  --continuous        Run continuous monitoring (default)"
    echo "  --interval SECONDS  Set monitoring interval (default: 300)"
    echo "  --help              Show this help message"
    echo ""
    echo "Examples:"
    echo "  $0 --once                    # Single health check"
    echo "  $0 --continuous --interval 60  # Monitor every minute"
}

# Main execution
main() {
    local mode="continuous"
    local interval=300
    
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --once)
                mode="once"
                shift
                ;;
            --continuous)
                mode="continuous"
                shift
                ;;
            --interval)
                interval="${2:-300}"
                shift 2
                ;;
            --help)
                show_usage
                exit 0
                ;;
            *)
                echo "Unknown option: $1" >&2
                show_usage >&2
                exit 1
                ;;
        esac
    done
    
    case "$mode" in
        "once")
            generate_health_report
            ;;
        "continuous")
            run_continuous_monitoring "$interval"
            ;;
    esac
}

# Handle signals gracefully
trap 'log_info "Monitoring stopped by user"; exit 0' INT TERM

# Run main function
main "$@"
