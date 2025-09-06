#!/bin/bash
# Emergency Recovery Script for MT Pipeline
# Use this script when the pipeline gets stuck or fails unexpectedly

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Colors
RED='\033[0;31m'
YELLOW='\033[1;33m'
GREEN='\033[0;32m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() { echo -e "${BLUE}[INFO]${NC} $*"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $*"; }

# Function to safely terminate hung processes
terminate_hung_processes() {
    local force="${1:-false}"
    
    log_info "Checking for hung MT pipeline processes..."
    
    # Find processes related to the pipeline
    local processes=(
        "mt_pipeline.sh"
        "fasterq-dump"
        "sam-dump" 
        "minimap2"
        "samtools sort"
        "bcftools"
    )
    
    local found_processes=()
    for process in "${processes[@]}"; do
        local pids=$(pgrep -f "$process" 2>/dev/null || true)
        if [[ -n "$pids" ]]; then
            for pid in $pids; do
                local cmd=$(ps -p "$pid" -o cmd= 2>/dev/null || echo "unknown")
                local elapsed=$(ps -p "$pid" -o etime= 2>/dev/null | xargs || echo "unknown")
                found_processes+=("$pid:$process:$elapsed:$cmd")
            done
        fi
    done
    
    if [[ ${#found_processes[@]} -eq 0 ]]; then
        log_success "No hung pipeline processes found"
        return 0
    fi
    
    log_warn "Found ${#found_processes[@]} potentially hung processes:"
    for proc_info in "${found_processes[@]}"; do
        IFS=':' read -r pid process elapsed cmd <<< "$proc_info"
        log_warn "  PID $pid ($process, running $elapsed): $(echo "$cmd" | cut -c1-60)..."
    done
    
    if [[ "$force" != "true" ]]; then
        echo ""
        read -p "Terminate these processes? [y/N]: " -n 1 -r
        echo ""
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            log_info "Process termination cancelled"
            return 1
        fi
    fi
    
    # Terminate processes gracefully first
    log_info "Terminating processes gracefully (SIGTERM)..."
    for proc_info in "${found_processes[@]}"; do
        IFS=':' read -r pid process elapsed cmd <<< "$proc_info"
        if kill -0 "$pid" 2>/dev/null; then
            log_info "  Terminating PID $pid ($process)..."
            kill -TERM "$pid" 2>/dev/null || true
        fi
    done
    
    # Wait a bit for graceful termination
    sleep 10
    
    # Force kill if still running
    log_info "Force killing any remaining processes (SIGKILL)..."
    for proc_info in "${found_processes[@]}"; do
        IFS=':' read -r pid process elapsed cmd <<< "$proc_info"
        if kill -0 "$pid" 2>/dev/null; then
            log_warn "  Force killing PID $pid ($process)..."
            kill -KILL "$pid" 2>/dev/null || true
        fi
    done
    
    log_success "Process termination completed"
}

# Function to clean up temporary files and directories
cleanup_temp_files() {
    local force="${1:-false}"
    
    log_info "Cleaning up temporary files and directories..."
    
    # Locations to check
    local temp_locations=(
        "/tmp"
        "/mnt/data"
        "."
    )
    
    local cleanup_patterns=(
        "fasterq.tmp*"
        "mt_batch_*"
        "*_tmp"
        "sort_*"
        "data_access_*.html"
    )
    
    local total_size=0
    local file_count=0
    
    for location in "${temp_locations[@]}"; do
        if [[ ! -d "$location" ]]; then
            continue
        fi
        
        log_info "Checking $location for temporary files..."
        
        for pattern in "${cleanup_patterns[@]}"; do
            local files=$(find "$location" -maxdepth 3 -name "$pattern" 2>/dev/null || true)
            if [[ -n "$files" ]]; then
                while IFS= read -r file; do
                    if [[ -f "$file" ]]; then
                        local size=$(stat -c%s "$file" 2>/dev/null || echo "0")
                        total_size=$((total_size + size))
                        file_count=$((file_count + 1))
                        log_info "  Found: $file ($(numfmt --to=iec "$size"))"
                    elif [[ -d "$file" ]]; then
                        local dir_size=$(du -sb "$file" 2>/dev/null | cut -f1 || echo "0")
                        total_size=$((total_size + dir_size))
                        file_count=$((file_count + 1))
                        log_info "  Found dir: $file ($(numfmt --to=iec "$dir_size"))"
                    fi
                done <<< "$files"
            fi
        done
    done
    
    if [[ $file_count -eq 0 ]]; then
        log_success "No temporary files found to clean up"
        return 0
    fi
    
    local total_size_human=$(numfmt --to=iec "$total_size")
    log_warn "Found $file_count temporary items totaling $total_size_human"
    
    if [[ "$force" != "true" ]]; then
        echo ""
        read -p "Remove these temporary files? [y/N]: " -n 1 -r
        echo ""
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            log_info "Cleanup cancelled"
            return 1
        fi
    fi
    
    # Perform cleanup
    log_info "Removing temporary files..."
    local removed_count=0
    
    for location in "${temp_locations[@]}"; do
        if [[ ! -d "$location" ]]; then
            continue
        fi
        
        for pattern in "${cleanup_patterns[@]}"; do
            local files=$(find "$location" -maxdepth 3 -name "$pattern" 2>/dev/null || true)
            if [[ -n "$files" ]]; then
                while IFS= read -r file; do
                    if rm -rf "$file" 2>/dev/null; then
                        removed_count=$((removed_count + 1))
                        log_info "  Removed: $file"
                    else
                        log_warn "  Failed to remove: $file"
                    fi
                done <<< "$files"
            fi
        done
    done
    
    log_success "Cleanup completed: removed $removed_count items, freed $total_size_human"
}

# Function to check and fix common issues
fix_common_issues() {
    log_info "Checking and fixing common pipeline issues..."
    
    # Check disk space
    log_info "Checking disk space..."
    for mount in "/mnt/data" "/tmp" "/"; do
        if [[ -d "$mount" ]]; then
            local available=$(df -BG "$mount" | tail -1 | awk '{print int($4)}')
            local usage=$(df -h "$mount" | tail -1)
            log_info "  $mount: $usage"
            
            if [[ $available -lt 50 ]]; then
                log_warn "  Low disk space on $mount: ${available}GB available"
            fi
        fi
    done
    
    # Check for orphaned lock files
    log_info "Checking for orphaned lock files..."
    local lock_files=$(find . -name "*.lock" -type f 2>/dev/null || true)
    if [[ -n "$lock_files" ]]; then
        log_warn "Found lock files:"
        echo "$lock_files" | while read -r lock_file; do
            log_warn "  $lock_file"
        done
        
        read -p "Remove lock files? [y/N]: " -n 1 -r
        echo ""
        if [[ $REPLY =~ ^[Yy]$ ]]; then
            echo "$lock_files" | while read -r lock_file; do
                rm -f "$lock_file" && log_info "  Removed: $lock_file"
            done
        fi
    else
        log_success "No orphaned lock files found"
    fi
    
    # Check process status directory
    local status_dir="/tmp/mt_pipeline_status"
    if [[ -d "$status_dir" ]]; then
        log_info "Cleaning up process status directory..."
        local status_files=$(find "$status_dir" -name "*.status" -type f 2>/dev/null | wc -l)
        if [[ $status_files -gt 0 ]]; then
            log_info "  Found $status_files status files"
            rm -rf "$status_dir"
            log_success "  Cleaned up process status directory"
        fi
    fi
    
    # Check environment
    log_info "Checking micromamba environment..."
    if command -v micromamba >/dev/null 2>&1; then
        if micromamba env list 2>/dev/null | grep -q "mito_pipeline"; then
            log_success "  mito_pipeline environment is available"
        else
            log_warn "  mito_pipeline environment not found"
        fi
    else
        log_warn "  micromamba not found in PATH"
    fi
}

# Function to generate recovery report
generate_recovery_report() {
    log_info "=== PIPELINE RECOVERY REPORT ==="
    
    # System status
    log_info "System Status:"
    log_info "  Memory: $(free -h | grep Mem:)"
    log_info "  Load: $(uptime | grep -o 'load average:.*')"
    
    # Disk usage
    log_info "Disk Usage:"
    for mount in "/mnt/data" "/tmp" "/"; do
        if [[ -d "$mount" ]]; then
            log_info "  $mount: $(df -h "$mount" | tail -1)"
        fi
    done
    
    # Process status
    log_info "Related Processes:"
    local procs=$(ps aux | grep -E "(mt_pipeline|fasterq-dump|sam-dump|minimap2)" | grep -v grep || true)
    if [[ -n "$procs" ]]; then
        echo "$procs" | while read -r line; do
            log_info "  $line"
        done
    else
        log_info "  No related processes running"
    fi
    
    # Recent logs
    log_info "Recent Log Files:"
    local recent_logs=$(find . -name "*.log" -mmin -60 -type f 2>/dev/null | head -5)
    if [[ -n "$recent_logs" ]]; then
        echo "$recent_logs" | while read -r log_file; do
            local size=$(du -h "$log_file" | cut -f1)
            local mtime=$(stat -c %y "$log_file" | cut -d. -f1)
            log_info "  $log_file ($size, modified: $mtime)"
        done
    else
        log_info "  No recent log files found"
    fi
    
    log_info "=== END RECOVERY REPORT ==="
}

# Function to show usage
show_usage() {
    echo "Usage: $0 [COMMAND] [OPTIONS]"
    echo ""
    echo "Commands:"
    echo "  kill-processes     Terminate hung pipeline processes"
    echo "  cleanup           Clean up temporary files and directories"
    echo "  fix-issues        Check and fix common issues"
    echo "  full-recovery     Perform complete recovery (all of the above)"
    echo "  report           Generate recovery status report"
    echo ""
    echo "Options:"
    echo "  --force           Skip confirmation prompts"
    echo "  --help            Show this help message"
    echo ""
    echo "Examples:"
    echo "  $0 report                    # Generate status report"
    echo "  $0 kill-processes --force    # Force terminate hung processes"
    echo "  $0 full-recovery            # Complete recovery with prompts"
}

# Main execution
main() {
    local command=""
    local force=false
    
    while [[ $# -gt 0 ]]; do
        case "$1" in
            kill-processes|cleanup|fix-issues|full-recovery|report)
                command="$1"
                shift
                ;;
            --force)
                force=true
                shift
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
    
    if [[ -z "$command" ]]; then
        echo "No command specified" >&2
        show_usage >&2
        exit 1
    fi
    
    log_info "Starting emergency recovery: $command"
    if [[ "$force" == "true" ]]; then
        log_warn "Force mode enabled - skipping confirmations"
    fi
    
    case "$command" in
        "kill-processes")
            terminate_hung_processes "$force"
            ;;
        "cleanup")
            cleanup_temp_files "$force"
            ;;
        "fix-issues")
            fix_common_issues
            ;;
        "full-recovery")
            log_info "Performing full recovery..."
            terminate_hung_processes "$force"
            cleanup_temp_files "$force"
            fix_common_issues
            generate_recovery_report
            log_success "Full recovery completed"
            ;;
        "report")
            generate_recovery_report
            ;;
    esac
}

# Run main function
main "$@"
