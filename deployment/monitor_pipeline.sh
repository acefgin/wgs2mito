#!/bin/bash
# MT Pipeline Monitoring and Management Utilities
# ===============================================
#
# This script provides real-time monitoring and management capabilities
# for MT pipeline instances running on AWS EC2.
#
# Features:
# - Real-time instance monitoring with SSH
# - Pipeline progress tracking  
# - Log streaming and analysis
# - Resource usage monitoring
# - Automatic result downloading
# - Cost tracking

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/config.yaml"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
NC='\033[0m'

# Configuration
DEFAULT_KEY_PATH="$HOME/.ssh/mito_pipeline.pem"
DEFAULT_USER="ubuntu"
REFRESH_INTERVAL=30

log_info() { echo -e "${BLUE}[INFO]${NC} $*"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $*"; }
log_warning() { echo -e "${YELLOW}[WARNING]${NC} $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }

# Get instance details
get_instance_details() {
    local instance_id="$1"
    
    aws ec2 describe-instances \
        --instance-ids "$instance_id" \
        --query 'Reservations[0].Instances[0].[InstanceId,State.Name,PublicIpAddress,InstanceType,LaunchTime]' \
        --output text 2>/dev/null || echo "ERROR: Instance not found"
}

# Check if instance is accessible via SSH
check_ssh_connectivity() {
    local public_ip="$1"
    local key_path="${2:-$DEFAULT_KEY_PATH}"
    local user="${3:-$DEFAULT_USER}"
    
    if [[ -z "$public_ip" || "$public_ip" == "None" ]]; then
        return 1
    fi
    
    if [[ ! -f "$key_path" ]]; then
        log_warning "SSH key not found: $key_path"
        return 1
    fi
    
    # Test SSH connectivity with timeout
    if timeout 10 ssh -i "$key_path" -o ConnectTimeout=5 -o StrictHostKeyChecking=no \
        "$user@$public_ip" "echo 'SSH_OK'" &>/dev/null; then
        return 0
    else
        return 1
    fi
}

# Get pipeline status from instance
get_pipeline_status() {
    local public_ip="$1"
    local key_path="${2:-$DEFAULT_KEY_PATH}"
    local user="${3:-$DEFAULT_USER}"
    
    local ssh_cmd="ssh -i $key_path -o ConnectTimeout=10 -o StrictHostKeyChecking=no $user@$public_ip"
    
    # Check if pipeline is running
    local pipeline_running=false
    if $ssh_cmd "pgrep -f 'mt_pipeline\\|run_background' > /dev/null 2>&1"; then
        pipeline_running=true
    fi
    
    # Check if pipeline completed
    local pipeline_completed=false
    if $ssh_cmd "test -f /home/pipeline/mt_pipeline/PIPELINE_COMPLETED"; then
        pipeline_completed=true
    fi
    
    # Get current processing info
    local current_srr=""
    local total_srrs=0
    local completed_srrs=0
    
    # Try to get current SRR being processed
    current_srr=$($ssh_cmd "ps aux | grep -E 'SRR[0-9]+|DRR[0-9]+|ERR[0-9]+' | grep -v grep | head -1 | grep -oE '[SDE]RR[0-9]+' || echo ''" 2>/dev/null || echo "")
    
    # Count total SRRs in input file
    total_srrs=$($ssh_cmd "test -f /home/pipeline/mt_pipeline/data/srrs.txt && grep -v '^#' /home/pipeline/mt_pipeline/data/srrs.txt | grep -v '^[[:space:]]*$' | wc -l || echo 0" 2>/dev/null || echo "0")
    
    # Count completed SRRs from summary file
    completed_srrs=$($ssh_cmd "test -f /mnt/data/mt_results_*/run_summary.tsv && tail -n +2 /mnt/data/mt_results_*/run_summary.tsv | wc -l || echo 0" 2>/dev/null || echo "0")
    
    # Get resource usage
    local cpu_usage
    cpu_usage=$($ssh_cmd "top -bn1 | grep 'Cpu(s)' | awk '{print \$2}' | cut -d'%' -f1 || echo '0'" 2>/dev/null || echo "0")
    
    local memory_usage
    memory_usage=$($ssh_cmd "free | grep Mem | awk '{printf \"%.1f\", \$3/\$2 * 100.0}' || echo '0'" 2>/dev/null || echo "0")
    
    local disk_usage
    disk_usage=$($ssh_cmd "df /mnt/data 2>/dev/null | tail -1 | awk '{print \$5}' | cut -d'%' -f1 || echo '0'" 2>/dev/null || echo "0")
    
    echo "$pipeline_running|$pipeline_completed|$current_srr|$total_srrs|$completed_srrs|$cpu_usage|$memory_usage|$disk_usage"
}

# Stream logs from instance
stream_logs() {
    local instance_id="$1"
    local key_path="${2:-$DEFAULT_KEY_PATH}"
    local user="${3:-$DEFAULT_USER}"
    
    local details
    details=$(get_instance_details "$instance_id")
    
    if [[ "$details" == *"ERROR"* ]]; then
        log_error "Instance not found: $instance_id"
        return 1
    fi
    
    local public_ip
    public_ip=$(echo "$details" | awk '{print $3}')
    
    if ! check_ssh_connectivity "$public_ip" "$key_path" "$user"; then
        log_error "Cannot connect to instance via SSH"
        return 1
    fi
    
    log_info "Streaming logs from instance $instance_id..."
    log_info "Press Ctrl+C to stop streaming"
    
    local ssh_cmd="ssh -i $key_path -o StrictHostKeyChecking=no $user@$public_ip"
    
    # Find the most recent log file
    local log_file
    log_file=$($ssh_cmd "find /home/pipeline/mt_pipeline -name 'mt_batch_*.log' -o -name 'pipeline_*.log' | head -1" 2>/dev/null || echo "")
    
    if [[ -n "$log_file" ]]; then
        log_info "Following log file: $log_file"
        $ssh_cmd "tail -f $log_file"
    else
        log_warning "No log file found, showing system logs instead"
        $ssh_cmd "tail -f /var/log/mt_pipeline_init.log"
    fi
}

# Monitor single instance with real-time updates
monitor_instance() {
    local instance_id="$1"
    local key_path="${2:-$DEFAULT_KEY_PATH}"
    local user="${3:-$DEFAULT_USER}"
    
    log_info "Monitoring instance: $instance_id"
    log_info "Press Ctrl+C to stop monitoring"
    echo
    
    while true; do
        clear
        echo -e "${CYAN}=== MT Pipeline Instance Monitor ===${NC}"
        echo -e "${CYAN}Instance: $instance_id${NC}"
        echo -e "${CYAN}Time: $(date)${NC}"
        echo
        
        # Get instance details
        local details
        details=$(get_instance_details "$instance_id")
        
        if [[ "$details" == *"ERROR"* ]]; then
            log_error "Instance not found or terminated"
            break
        fi
        
        local state public_ip instance_type launch_time
        read -r _ state public_ip instance_type launch_time <<< "$details"
        
        echo -e "${BLUE}Instance Details:${NC}"
        echo "  State: $state"
        echo "  Type: $instance_type"
        echo "  Public IP: ${public_ip:-'None'}"
        echo "  Launch Time: $launch_time"
        echo
        
        # Calculate running time
        if [[ -n "$launch_time" ]]; then
            local launch_epoch
            launch_epoch=$(date -d "$launch_time" +%s 2>/dev/null || echo "0")
            local current_epoch
            current_epoch=$(date +%s)
            local running_seconds=$((current_epoch - launch_epoch))
            local running_hours=$((running_seconds / 3600))
            local running_minutes=$(((running_seconds % 3600) / 60))
            echo "  Running Time: ${running_hours}h ${running_minutes}m"
            echo
        fi
        
        # Get pipeline status if SSH is available
        if [[ "$state" == "running" ]] && [[ -n "$public_ip" ]] && [[ "$public_ip" != "None" ]]; then
            if check_ssh_connectivity "$public_ip" "$key_path" "$user"; then
                local status_info
                status_info=$(get_pipeline_status "$public_ip" "$key_path" "$user")
                
                local pipeline_running pipeline_completed current_srr total_srrs completed_srrs cpu_usage memory_usage disk_usage
                IFS='|' read -r pipeline_running pipeline_completed current_srr total_srrs completed_srrs cpu_usage memory_usage disk_usage <<< "$status_info"
                
                echo -e "${GREEN}Pipeline Status:${NC}"
                if [[ "$pipeline_completed" == "true" ]]; then
                    echo -e "  Status: ${GREEN}✓ COMPLETED${NC}"
                elif [[ "$pipeline_running" == "true" ]]; then
                    echo -e "  Status: ${YELLOW}🔄 RUNNING${NC}"
                else
                    echo -e "  Status: ${BLUE}⏳ INITIALIZING${NC}"
                fi
                
                if [[ -n "$current_srr" ]]; then
                    echo "  Current Sample: $current_srr"
                fi
                
                if [[ "$total_srrs" -gt 0 ]]; then
                    local progress_pct=$((completed_srrs * 100 / total_srrs))
                    echo "  Progress: $completed_srrs/$total_srrs samples (${progress_pct}%)"
                    
                    # Progress bar
                    local bar_length=30
                    local filled_length=$((progress_pct * bar_length / 100))
                    local bar=""
                    for ((i=0; i<filled_length; i++)); do bar+="█"; done
                    for ((i=filled_length; i<bar_length; i++)); do bar+="░"; done
                    echo "  Progress: [$bar] ${progress_pct}%"
                fi
                echo
                
                echo -e "${PURPLE}Resource Usage:${NC}"
                echo "  CPU: ${cpu_usage}%"
                echo "  Memory: ${memory_usage}%"
                echo "  Disk: ${disk_usage}%"
                echo
                
                # Show recent activity
                echo -e "${CYAN}Recent Activity:${NC}"
                local ssh_cmd="ssh -i $key_path -o StrictHostKeyChecking=no $user@$public_ip"
                $ssh_cmd "tail -3 /home/pipeline/mt_pipeline/mt_batch_*.log 2>/dev/null || tail -3 /var/log/mt_pipeline_init.log 2>/dev/null || echo 'No recent logs available'" | \
                    while IFS= read -r line; do
                        echo "  $line"
                    done
                
            else
                echo -e "${YELLOW}Pipeline Status: SSH not available yet${NC}"
            fi
        else
            echo -e "${YELLOW}Pipeline Status: Instance not running${NC}"
        fi
        
        echo
        echo -e "${CYAN}Press Ctrl+C to stop monitoring${NC}"
        
        sleep "$REFRESH_INTERVAL"
    done
}

# Download results from completed instance
download_results() {
    local instance_id="$1"
    local output_dir="${2:-./results}"
    local key_path="${3:-$DEFAULT_KEY_PATH}"
    local user="${4:-$DEFAULT_USER}"
    
    local details
    details=$(get_instance_details "$instance_id")
    
    if [[ "$details" == *"ERROR"* ]]; then
        log_error "Instance not found: $instance_id"
        return 1
    fi
    
    local public_ip
    public_ip=$(echo "$details" | awk '{print $3}')
    
    if ! check_ssh_connectivity "$public_ip" "$key_path" "$user"; then
        log_error "Cannot connect to instance via SSH"
        return 1
    fi
    
    log_info "Downloading results from instance $instance_id..."
    log_info "Output directory: $output_dir"
    
    # Create output directory
    mkdir -p "$output_dir"
    
    local ssh_cmd="ssh -i $key_path -o StrictHostKeyChecking=no $user@$public_ip"
    local scp_cmd="scp -i $key_path -o StrictHostKeyChecking=no"
    
    # Check if pipeline completed
    if $ssh_cmd "test -f /home/pipeline/mt_pipeline/PIPELINE_COMPLETED"; then
        log_success "Pipeline completed, downloading results..."
        
        # Find results directory
        local results_dir
        results_dir=$($ssh_cmd "find /mnt/data -maxdepth 1 -type d -name 'mt_results_*' | head -1" 2>/dev/null || echo "")
        
        if [[ -n "$results_dir" ]]; then
            log_info "Found results directory: $results_dir"
            
            # Download key results
            local download_items=(
                "$results_dir/consensus"
                "$results_dir/run_summary.tsv"
                "$results_dir/logs"
                "$results_dir/*.depth.tsv"
                "/home/pipeline/mt_pipeline/completion_summary.txt"
            )
            
            for item in "${download_items[@]}"; do
                if $ssh_cmd "test -e $item"; then
                    log_info "Downloading: $(basename "$item")"
                    $scp_cmd -r "$user@$public_ip:$item" "$output_dir/" || \
                        log_warning "Failed to download: $item"
                fi
            done
            
            log_success "Results downloaded to: $output_dir"
            
            # Show summary
            if [[ -f "$output_dir/run_summary.tsv" ]]; then
                local sample_count
                sample_count=$(tail -n +2 "$output_dir/run_summary.tsv" | wc -l)
                log_info "Processed $sample_count samples"
            fi
            
        else
            log_warning "No results directory found on instance"
        fi
        
    else
        log_warning "Pipeline not completed yet"
        log_info "Use monitor command to check progress"
    fi
}

# Show usage
show_usage() {
    cat << EOF
MT Pipeline Monitoring Utilities
================================

Usage: $0 <command> [options]

Commands:
  monitor INSTANCE_ID     Monitor instance with real-time updates
  stream INSTANCE_ID      Stream logs from instance
  download INSTANCE_ID    Download results from completed instance
  status INSTANCE_ID      Get current status of instance
  help                    Show this help

Options:
  --key PATH              SSH private key path (default: ~/.ssh/mito_pipeline.pem)
  --user USER             SSH username (default: ubuntu)
  --output DIR            Output directory for downloads (default: ./results)

Examples:
  # Monitor instance with real-time updates
  $0 monitor i-1234567890abcdef0
  
  # Stream logs in real-time
  $0 stream i-1234567890abcdef0
  
  # Download results
  $0 download i-1234567890abcdef0 --output ./my_results/
  
  # Get current status
  $0 status i-1234567890abcdef0
  
  # Use custom SSH key
  $0 monitor i-1234567890abcdef0 --key /path/to/my-key.pem

Requirements:
  - AWS CLI configured
  - SSH private key for instance access
  - Instance must have SSH access enabled
EOF
}

# Main command dispatcher
main() {
    if [[ $# -eq 0 ]]; then
        show_usage
        exit 1
    fi
    
    local command="$1"
    shift
    
    # Parse common options
    local key_path="$DEFAULT_KEY_PATH"
    local user="$DEFAULT_USER"
    local output_dir="./results"
    local instance_id=""
    
    # Parse arguments
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --key) key_path="$2"; shift 2 ;;
            --user) user="$2"; shift 2 ;;
            --output) output_dir="$2"; shift 2 ;;
            --help|-h) show_usage; exit 0 ;;
            -*) log_error "Unknown option: $1"; show_usage; exit 1 ;;
            *) instance_id="$1"; shift ;;
        esac
    done
    
    case "$command" in
        "monitor")
            if [[ -z "$instance_id" ]]; then
                log_error "Instance ID required"
                exit 1
            fi
            monitor_instance "$instance_id" "$key_path" "$user"
            ;;
        "stream")
            if [[ -z "$instance_id" ]]; then
                log_error "Instance ID required"
                exit 1
            fi
            stream_logs "$instance_id" "$key_path" "$user"
            ;;
        "download")
            if [[ -z "$instance_id" ]]; then
                log_error "Instance ID required"
                exit 1
            fi
            download_results "$instance_id" "$output_dir" "$key_path" "$user"
            ;;
        "status")
            if [[ -z "$instance_id" ]]; then
                log_error "Instance ID required"
                exit 1
            fi
            local details
            details=$(get_instance_details "$instance_id")
            if [[ "$details" == *"ERROR"* ]]; then
                log_error "Instance not found: $instance_id"
                exit 1
            fi
            echo "$details" | awk '{print "Instance ID: " $1 "\nState: " $2 "\nPublic IP: " $3 "\nInstance Type: " $4 "\nLaunch Time: " $5}'
            ;;
        "help")
            show_usage
            ;;
        *)
            log_error "Unknown command: $command"
            show_usage
            exit 1
            ;;
    esac
}

main "$@"

