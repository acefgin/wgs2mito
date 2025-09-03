#!/usr/bin/env bash
# aws_mt_batch_profile.sh - AWS m7gd.2xlarge specific optimization profiles for mt_batch.sh

# Usage: source aws_mt_batch_profile.sh before running mt_batch.sh
# Or: bash aws_mt_batch_profile.sh [profile] <mt_batch.sh args>

set -euo pipefail

# Detect AWS instance type
detect_aws_instance() {
    if command -v curl >/dev/null 2>&1; then
        local instance_type
        instance_type=$(timeout 5 curl -s http://169.254.169.254/latest/meta-data/instance-type 2>/dev/null || echo "unknown")
        echo "$instance_type"
    else
        echo "unknown"
    fi
}

# AWS m7gd.2xlarge optimization profiles
setup_aws_m7gd_2xlarge() {
    local profile="${1:-balanced}"
    
    echo "=== AWS m7gd.2xlarge Optimization Profile: $profile ==="
    echo "Instance specs: 8 vCPUs, 32GB RAM, 475GB NVMe SSD"
    
    case "$profile" in
        "cpu-intensive")
            echo "CPU-intensive profile: Maximizing CPU utilization for compute-heavy samples"
            export MT_BATCH_THREADS=2
            export MT_BATCH_JOBS=4
            export PREFETCH_VERIFY_OPTS="--verify no"  # Skip integrity checks for speed
            ;;
        "io-intensive")
            echo "I/O-intensive profile: Optimizing for large file downloads and processing"
            export MT_BATCH_THREADS=6
            export MT_BATCH_JOBS=1
            export PREFETCH_VERIFY_OPTS="--verify no"
            # Increase download concurrency
            export NCBI_SETTINGS="/tmp/ncbi_settings"
            mkdir -p "$(dirname "$NCBI_SETTINGS")"
            cat > "$NCBI_SETTINGS" << 'EOF'
/net/conn/timeout = 30
/net/conn/retries = 3
/net/conn/read_timeout = 60
EOF
            ;;
        "memory-optimized")
            echo "Memory-optimized profile: Conservative memory usage for large samples"
            export MT_BATCH_THREADS=4
            export MT_BATCH_JOBS=2
            export PREFETCH_VERIFY_OPTS="--verify yes"
            ;;
        "balanced"|*)
            echo "Balanced profile: General-purpose optimization"
            export MT_BATCH_THREADS=4
            export MT_BATCH_JOBS=2
            export PREFETCH_VERIFY_OPTS="--verify no"
            ;;
    esac
    
    # Common AWS optimizations
    echo "Applying common AWS optimizations..."
    
    # Set up local NVMe SSD usage - prioritize user's mount point
    export AWS_LOCAL_NVME="/tmp"
    if [[ -d "/mnt/data" && -w "/mnt/data" ]]; then
        AWS_LOCAL_NVME="/mnt/data"
        echo "  - Detected NVMe mount at /mnt/data"
    elif [[ -d "/mnt" && -w "/mnt" ]]; then
        AWS_LOCAL_NVME="/mnt"
    fi
    
    # Network optimizations for SRA downloads
    export NET_BUFFER_SIZE="16777216"  # 16MB buffer
    
    # Logging optimizations
    export LOG_LEVEL="INFO"
    
    echo "Configuration applied:"
    echo "  - Threads per job: $MT_BATCH_THREADS"
    echo "  - Parallel jobs: $MT_BATCH_JOBS"
    echo "  - Local storage: $AWS_LOCAL_NVME"
    echo "  - Prefetch verification: $PREFETCH_VERIFY_OPTS"
    echo ""
}

# Monitor system resources during execution
monitor_resources() {
    local outdir="$1"
    local monitor_log="$outdir/logs/resource_monitor.log"
    
    echo "Starting resource monitoring -> $monitor_log"
    
    {
        echo "Timestamp,CPU_Percent,Memory_Used_GB,Memory_Available_GB,Disk_Used_Percent,Network_RX_MB,Network_TX_MB"
        while true; do
            local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
            local cpu_percent=$(top -bn1 | grep "Cpu(s)" | awk '{print $2}' | cut -d'%' -f1)
            local mem_info=$(free -g | grep "^Mem:")
            local mem_used=$(echo "$mem_info" | awk '{print $3}')
            local mem_available=$(echo "$mem_info" | awk '{print $7}')
            local disk_used=$(df -h / | tail -1 | awk '{print $5}' | cut -d'%' -f1)
            
            # Network stats (simplified)
            local net_stats=$(cat /proc/net/dev | grep -E "(eth0|ens|en)" | head -1)
            local net_rx_mb=0 net_tx_mb=0
            if [[ -n "$net_stats" ]]; then
                net_rx_mb=$(echo "$net_stats" | awk '{printf "%.1f", $2/1024/1024}')
                net_tx_mb=$(echo "$net_stats" | awk '{printf "%.1f", $10/1024/1024}')
            fi
            
            echo "$timestamp,$cpu_percent,$mem_used,$mem_available,$disk_used,$net_rx_mb,$net_tx_mb"
            sleep 30
        done
    } > "$monitor_log" &
    
    local monitor_pid=$!
    echo "Resource monitor started (PID: $monitor_pid)"
    echo "$monitor_pid" > "$outdir/tmp/monitor.pid"
}

# Stop resource monitoring
stop_monitoring() {
    local outdir="$1"
    local pid_file="$outdir/tmp/monitor.pid"
    
    if [[ -f "$pid_file" ]]; then
        local monitor_pid=$(cat "$pid_file")
        if kill -0 "$monitor_pid" 2>/dev/null; then
            kill "$monitor_pid"
            echo "Resource monitoring stopped"
        fi
        rm -f "$pid_file"
    fi
}

# Create AWS-optimized mt_batch wrapper
create_aws_wrapper() {
    local script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    local wrapper_script="$script_dir/aws_mt_batch.sh"
    
    cat > "$wrapper_script" << 'EOF'
#!/usr/bin/env bash
# AWS-optimized wrapper for mt_batch.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/aws_mt_batch_profile.sh"

# Detect AWS instance and apply optimizations
INSTANCE_TYPE=$(detect_aws_instance)
case "$INSTANCE_TYPE" in
    "m7gd.2xlarge")
        echo "Detected AWS m7gd.2xlarge instance"
        setup_aws_m7gd_2xlarge "${AWS_PROFILE:-balanced}"
        ;;
    *)
        echo "Instance type: $INSTANCE_TYPE (using default settings)"
        ;;
esac

# Apply environment variables to mt_batch.sh arguments
MT_BATCH_ARGS=()
if [[ -n "${MT_BATCH_THREADS:-}" ]]; then
    MT_BATCH_ARGS+=(--threads "$MT_BATCH_THREADS")
fi
if [[ -n "${MT_BATCH_JOBS:-}" ]]; then
    MT_BATCH_ARGS+=(--jobs "$MT_BATCH_JOBS")
fi

# Start resource monitoring if requested
if [[ "${ENABLE_MONITORING:-}" == "true" ]] && [[ $# -ge 3 ]]; then
    monitor_resources "$3" &
    trap "stop_monitoring '$3'" EXIT
fi

# Execute mt_batch.sh with optimized parameters
echo "Executing: $SCRIPT_DIR/mt_batch.sh $* ${MT_BATCH_ARGS[*]}"
exec bash "$SCRIPT_DIR/mt_batch.sh" "$@" "${MT_BATCH_ARGS[@]}"
EOF
    
    chmod +x "$wrapper_script"
    echo "Created AWS wrapper: $wrapper_script"
}

# Main execution
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    # Script is being executed directly
    case "${1:-help}" in
        "cpu-intensive"|"io-intensive"|"memory-optimized"|"balanced")
            PROFILE="$1"; shift
            setup_aws_m7gd_2xlarge "$PROFILE"
            
            # Run mt_batch.sh with remaining arguments
            SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
            if [[ $# -ge 3 ]]; then
                exec bash "$SCRIPT_DIR/mt_batch.sh" "$@" --threads "$MT_BATCH_THREADS" --jobs "$MT_BATCH_JOBS"
            else
                echo "Usage: $0 [profile] <srr_list.txt> <mt_ref.fasta> <outdir> [additional options]"
                exit 1
            fi
            ;;
        "create-wrapper")
            create_aws_wrapper
            ;;
        "monitor")
            if [[ $# -ge 2 ]]; then
                monitor_resources "$2"
            else
                echo "Usage: $0 monitor <output_directory>"
                exit 1
            fi
            ;;
        "help"|*)
            cat << 'EOF'
AWS m7gd.2xlarge Optimization Profiles for mt_batch.sh

Usage:
  # Source for environment setup
  source aws_mt_batch_profile.sh

  # Direct execution with profile
  bash aws_mt_batch_profile.sh [profile] <mt_batch.sh args>

  # Create optimized wrapper script
  bash aws_mt_batch_profile.sh create-wrapper

Profiles:
  balanced        - General-purpose (4 threads, 2 jobs) [default]
  cpu-intensive   - Max CPU utilization (2 threads, 4 jobs)
  io-intensive    - Optimized for large downloads (6 threads, 1 job)
  memory-optimized- Conservative memory usage (4 threads, 2 jobs)

Examples:
  bash aws_mt_batch_profile.sh cpu-intensive samples.txt ref.fa output/
  AWS_PROFILE=io-intensive ENABLE_MONITORING=true bash aws_mt_batch.sh samples.txt ref.fa output/

Environment Variables:
  AWS_PROFILE        - Override profile selection
  ENABLE_MONITORING  - Set to 'true' to enable resource monitoring
  MT_BATCH_THREADS   - Override thread count
  MT_BATCH_JOBS      - Override job count
EOF
            ;;
    esac
fi
