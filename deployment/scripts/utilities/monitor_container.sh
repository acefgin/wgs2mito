#!/bin/bash
# Container Monitoring Script for Mitochondrial Pipeline
# 
# Provides real-time monitoring of pipeline performance within container

set -euo pipefail

# Configuration
MONITOR_INTERVAL=30
LOG_FILE="/pipeline/logs/container_monitor.log"
METRICS_FILE="/pipeline/logs/container_metrics.json"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'
BOLD='\033[1m'

# Simplified header function (unused now)
print_header() {
    echo -e "${CYAN}Pipeline Job Monitor${NC}"
}

get_container_stats() {
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    
    # Only collect pipeline process count for simplified monitoring
    local pipeline_processes=$(ps aux | grep -E "(parallel|sam-dump|fasterq-dump|bwa|samtools)" | grep -v grep | wc -l)
    
    echo "$timestamp,$pipeline_processes" >> "$LOG_FILE"
    
    # Simplified JSON metrics
    cat > "$METRICS_FILE" << EOF
{
    "timestamp": "$timestamp",
    "processes": {
        "pipeline_active": $pipeline_processes
    }
}
EOF
}

get_pipeline_stats() {
    local completed=0
    local failed=0
    local running=0
    
    # Check for job logs
    if [[ -f "/pipeline/results/logs/aligned_jobs.log" ]]; then
        completed=$(grep -c "Exitval:0" /pipeline/results/logs/aligned_jobs.log 2>/dev/null || echo "0")
        failed=$(grep -c "Exitval:[1-9]" /pipeline/results/logs/aligned_jobs.log 2>/dev/null || echo "0")
    fi
    
    # Count running processes
    running=$(ps aux | grep -E "(parallel|sam-dump|fasterq-dump|bwa|samtools)" | grep -v grep | wc -l)
    
    # Count output files
    local mito_fasta_files=$(find /pipeline/results/mito_fasta -name "*_mito_sequences.fasta" 2>/dev/null | wc -l || echo "0")
    local bam_files=$(find /pipeline/results/bam -name "*.bam" 2>/dev/null | wc -l || echo "0")
    
    echo "$completed,$failed,$running,$mito_fasta_files,$bam_files,0"
}

display_monitor() {
    echo -e "${CYAN}Starting Pipeline Job Monitor${NC}"
    echo -e "Monitoring sub-job status every ${MONITOR_INTERVAL} seconds..."
    echo ""
    
    while true; do
        local timestamp=$(date '+%H:%M:%S')
        
        # Pipeline job status
        local pipeline_stats=$(get_pipeline_stats)
        IFS=',' read -r completed failed running mito_fasta_files bam_files vcf_files <<< "$pipeline_stats"
        
        echo -e "${timestamp} - ${GREEN}Completed: $completed${NC} | ${RED}Failed: $failed${NC} | ${YELLOW}Running: $running${NC} | Output files: $mito_fasta_files"
        
        # Show active pipeline processes if any
        local active_pipeline=$(ps aux | grep -E "(sam-dump|fasterq-dump|parallel)" | grep -v grep)
        if [[ -n "$active_pipeline" ]]; then
            local process_count=$(echo "$active_pipeline" | wc -l)
            echo "  Active processes: $process_count pipeline jobs running"
        fi
        
        sleep $MONITOR_INTERVAL
    done
}

# JSON API endpoint simulation
start_metrics_api() {
    local port=${1:-8080}
    
    echo "Starting metrics API on port $port..."
    
    # Simple HTTP server for metrics
    while true; do
        if command -v nc >/dev/null 2>&1; then
            {
                echo -e "HTTP/1.1 200 OK\r"
                echo -e "Content-Type: application/json\r"
                echo -e "Access-Control-Allow-Origin: *\r"
                echo -e "\r"
                if [[ -f "$METRICS_FILE" ]]; then
                    cat "$METRICS_FILE"
                else
                    echo '{"error": "No metrics available"}'
                fi
            } | nc -l -p $port -q 1
        else
            echo "netcat not available, metrics API disabled"
            break
        fi
    done
}

# Cleanup function
cleanup() {
    echo -e "\n${YELLOW}Stopping monitor...${NC}"
    exit 0
}

# Set up signal handling
trap cleanup SIGINT SIGTERM

# Main execution
main() {
    local mode="${1:-display}"
    
    # Initialize log files
    mkdir -p /pipeline/logs
    echo "timestamp,pipeline_processes" > "$LOG_FILE"
    
    case "$mode" in
        "display"|"monitor")
            display_monitor
            ;;
        "api")
            local port="${2:-8080}"
            start_metrics_api "$port"
            ;;
        "stats")
            get_container_stats
            cat "$METRICS_FILE"
            ;;
        *)
            echo "Usage: $0 [display|api|stats] [port]"
            echo "  display - Interactive monitoring dashboard (default)"
            echo "  api     - Start metrics API server"
            echo "  stats   - Output current stats and exit"
            exit 1
            ;;
    esac
}

main "$@"
