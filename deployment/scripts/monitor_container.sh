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

print_header() {
    echo -e "${CYAN}========================================${NC}"
    echo -e "${CYAN}📊 Container Pipeline Monitor${NC}"
    echo -e "${CYAN}========================================${NC}"
}

get_container_stats() {
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    
    # CPU usage
    local cpu_usage=$(top -bn1 | grep "Cpu(s)" | awk '{print $2}' | sed 's/%us,//')
    
    # Memory usage
    local memory_usage=$(free | grep Mem | awk '{printf "%.1f", ($3/$2) * 100.0}')
    local memory_total=$(free -h | grep Mem | awk '{print $2}')
    local memory_used=$(free -h | grep Mem | awk '{print $3}')
    
    # Disk usage
    local disk_usage=$(df /pipeline | tail -1 | awk '{print $5}' | sed 's/%//')
    local disk_total=$(df -h /pipeline | tail -1 | awk '{print $2}')
    local disk_used=$(df -h /pipeline | tail -1 | awk '{print $3}')
    
    # Process count
    local total_processes=$(ps aux | wc -l)
    local pipeline_processes=$(ps aux | grep -E "(parallel|sam-dump|fasterq-dump|bwa|samtools)" | grep -v grep | wc -l)
    
    # Network I/O (if available)
    local network_rx=$(cat /proc/net/dev | grep eth0 | awk '{print $2}' || echo "0")
    local network_tx=$(cat /proc/net/dev | grep eth0 | awk '{print $10}' || echo "0")
    
    echo "$timestamp,$cpu_usage,$memory_usage,$disk_usage,$total_processes,$pipeline_processes,$network_rx,$network_tx" >> "$LOG_FILE"
    
    # Create JSON metrics for external consumption
    cat > "$METRICS_FILE" << EOF
{
    "timestamp": "$timestamp",
    "container_stats": {
        "cpu_usage_percent": $cpu_usage,
        "memory_usage_percent": $memory_usage,
        "memory_used": "$memory_used",
        "memory_total": "$memory_total",
        "disk_usage_percent": $disk_usage,
        "disk_used": "$disk_used",
        "disk_total": "$disk_total"
    },
    "processes": {
        "total": $total_processes,
        "pipeline_active": $pipeline_processes
    },
    "network": {
        "rx_bytes": $network_rx,
        "tx_bytes": $network_tx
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
    local consensus_files=$(find /pipeline/results/consensus -name "*.fasta" 2>/dev/null | wc -l || echo "0")
    local bam_files=$(find /pipeline/results/bam -name "*.bam" 2>/dev/null | wc -l || echo "0")
    local vcf_files=$(find /pipeline/results/vcf -name "*.vcf.gz" 2>/dev/null | wc -l || echo "0")
    
    echo "$completed,$failed,$running,$consensus_files,$bam_files,$vcf_files"
}

display_monitor() {
    while true; do
        clear
        print_header
        
        local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
        echo -e "${BLUE}Last update: $timestamp${NC}"
        echo ""
        
        # System resources
        echo -e "${BOLD}📊 System Resources${NC}"
        echo -e "${CYAN}CPU Usage:${NC}"
        top -bn1 | grep "Cpu(s)" | awk '{printf "  %s %s %s %s\n", $2, $3, $4, $5}'
        
        echo -e "${CYAN}Memory Usage:${NC}"
        free -h | grep "Mem:" | awk '{printf "  Used: %s/%s (%.1f%%)\n", $3, $2, ($3/$2)*100}'
        
        echo -e "${CYAN}Disk Usage:${NC}"
        df -h /pipeline | tail -1 | awk '{printf "  Used: %s/%s (%s)\n", $3, $2, $5}'
        
        # Pipeline status
        echo -e "\n${BOLD}🧬 Pipeline Status${NC}"
        local pipeline_stats=$(get_pipeline_stats)
        IFS=',' read -r completed failed running consensus_files bam_files vcf_files <<< "$pipeline_stats"
        
        echo -e "${CYAN}Job Status:${NC}"
        echo -e "  ${GREEN}Completed: $completed${NC}"
        echo -e "  ${RED}Failed: $failed${NC}"
        echo -e "  ${YELLOW}Running: $running${NC}"
        
        echo -e "${CYAN}Output Files:${NC}"
        echo -e "  Consensus: $consensus_files"
        echo -e "  BAM files: $bam_files"
        echo -e "  VCF files: $vcf_files"
        
        # Active processes
        echo -e "\n${BOLD}🔄 Active Processes${NC}"
        local active_pipeline=$(ps aux | grep -E "(parallel|sam-dump|fasterq-dump|bwa|samtools)" | grep -v grep)
        if [[ -n "$active_pipeline" ]]; then
            echo -e "${CYAN}Pipeline processes:${NC}"
            echo "$active_pipeline" | head -5 | awk '{printf "  %s (PID: %s, CPU: %s%%)\n", $11, $2, $3}'
            
            local process_count=$(echo "$active_pipeline" | wc -l)
            if [[ $process_count -gt 5 ]]; then
                echo -e "  ... and $((process_count - 5)) more processes"
            fi
        else
            echo -e "  ${GRAY}No active pipeline processes${NC}"
        fi
        
        # Recent activity
        echo -e "\n${BOLD}📝 Recent Activity${NC}"
        if [[ -f "/pipeline/results/aws_performance.log" ]]; then
            echo -e "${CYAN}Recent completions:${NC}"
            tail -3 /pipeline/results/aws_performance.log | grep "SUCCESS" | sed 's/^/  /' || echo "  No recent completions"
            
            echo -e "${CYAN}Recent errors:${NC}"
            tail -3 /pipeline/results/aws_performance.log | grep "ERROR" | sed 's/^/  /' || echo "  No recent errors"
        else
            echo -e "  No activity logs found"
        fi
        
        # AWS status (if available)
        if [[ "${AWS_AVAILABLE:-false}" == "true" ]]; then
            echo -e "\n${BOLD}☁️  AWS Status${NC}"
            echo -e "${CYAN}Region:${NC} ${AWS_DEFAULT_REGION:-unknown}"
            
            if [[ "${RUNNING_IN_ECS:-false}" == "true" ]]; then
                echo -e "${CYAN}Environment:${NC} AWS ECS/Fargate"
            elif [[ "${RUNNING_IN_EC2:-false}" == "true" ]]; then
                echo -e "${CYAN}Environment:${NC} AWS EC2"
            else
                echo -e "${CYAN}Environment:${NC} Container (AWS credentials available)"
            fi
        fi
        
        echo -e "\n${GRAY}Press Ctrl+C to exit monitoring${NC}"
        
        # Collect stats for logging
        get_container_stats
        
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
    echo "timestamp,cpu_usage,memory_usage,disk_usage,total_processes,pipeline_processes,network_rx,network_tx" > "$LOG_FILE"
    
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
