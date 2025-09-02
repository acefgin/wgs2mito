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
    
    # Enhanced process monitoring for unified parallel processing
    local sam_dump_processes=$(ps aux | grep -E "sam-dump" | grep -v grep | wc -l)
    local fasterq_dump_processes=$(ps aux | grep -E "fasterq-dump" | grep -v grep | wc -l)
    local parallel_processes=$(ps aux | grep -E "parallel" | grep -v grep | wc -l)
    local alignment_processes=$(ps aux | grep -E "(bwa|minimap2|samtools)" | grep -v grep | wc -l)
    local total_pipeline_processes=$((sam_dump_processes + fasterq_dump_processes + parallel_processes + alignment_processes))
    
    # Check for unified processing mode
    local unified_mode="false"
    if [[ $sam_dump_processes -gt 0 && $fasterq_dump_processes -gt 0 ]]; then
        unified_mode="true"
    fi
    
    echo "$timestamp,$total_pipeline_processes,$sam_dump_processes,$fasterq_dump_processes,$unified_mode" >> "$LOG_FILE"
    
    # Enhanced JSON metrics with unified processing information
    cat > "$METRICS_FILE" << EOF
{
    "timestamp": "$timestamp",
    "processing_mode": {
        "unified_parallel": $unified_mode,
        "simultaneous_job_types": $(( (sam_dump_processes > 0 ? 1 : 0) + (fasterq_dump_processes > 0 ? 1 : 0) ))
    },
    "processes": {
        "total_pipeline": $total_pipeline_processes,
        "sam_dump_jobs": $sam_dump_processes,
        "fasterq_dump_jobs": $fasterq_dump_processes,
        "parallel_coordinators": $parallel_processes,
        "alignment_tools": $alignment_processes
    }
}
EOF
}

get_pipeline_stats() {
    local completed=0
    local failed=0
    local running=0
    local aligned_completed=0
    local aligned_failed=0
    local nonaligned_completed=0
    local nonaligned_failed=0
    
    # Check for unified parallel processing logs
    if [[ -f "/pipeline/results/logs/parallel_unified.log" ]]; then
        # Unified processing mode - parse unified log
        completed=$(grep -c "Exitval:0" /pipeline/results/logs/parallel_unified.log 2>/dev/null || echo "0")
        failed=$(grep -c "Exitval:[1-9]" /pipeline/results/logs/parallel_unified.log 2>/dev/null || echo "0")
    else
        # Sequential processing mode - check separate logs
        if [[ -f "/pipeline/results/logs/parallel_aligned.log" ]]; then
            aligned_completed=$(grep -c "Exitval:0" /pipeline/results/logs/parallel_aligned.log 2>/dev/null || echo "0")
            aligned_failed=$(grep -c "Exitval:[1-9]" /pipeline/results/logs/parallel_aligned.log 2>/dev/null || echo "0")
        fi
        
        if [[ -f "/pipeline/results/logs/parallel_nonaligned.log" ]]; then
            nonaligned_completed=$(grep -c "Exitval:0" /pipeline/results/logs/parallel_nonaligned.log 2>/dev/null || echo "0")
            nonaligned_failed=$(grep -c "Exitval:[1-9]" /pipeline/results/logs/parallel_nonaligned.log 2>/dev/null || echo "0")
        fi
        
        completed=$((aligned_completed + nonaligned_completed))
        failed=$((aligned_failed + nonaligned_failed))
    fi
    
    # Count running processes by type
    local sam_dump_running=$(ps aux | grep -E "sam-dump" | grep -v grep | wc -l)
    local fasterq_dump_running=$(ps aux | grep -E "fasterq-dump" | grep -v grep | wc -l)
    local alignment_running=$(ps aux | grep -E "(bwa|minimap2|samtools)" | grep -v grep | wc -l)
    running=$((sam_dump_running + fasterq_dump_running + alignment_running))
    
    # Count output files
    local mito_fasta_files=$(find /pipeline/results/mito_fasta -name "*_mito_sequences.fasta" 2>/dev/null | wc -l || echo "0")
    local bam_files=$(find /pipeline/results/bam -name "*.bam" 2>/dev/null | wc -l || echo "0")
    
    echo "$completed,$failed,$running,$mito_fasta_files,$bam_files,$aligned_completed,$aligned_failed,$nonaligned_completed,$nonaligned_failed,$sam_dump_running,$fasterq_dump_running"
}

display_monitor() {
    echo -e "${CYAN}Starting Enhanced Pipeline Job Monitor${NC}"
    echo -e "Monitoring unified parallel processing every ${MONITOR_INTERVAL} seconds..."
    echo -e "${BLUE}Features: Unified processing detection, job type breakdown, real-time statistics${NC}"
    echo ""
    
    while true; do
        local timestamp=$(date '+%H:%M:%S')
        
        # Enhanced pipeline job status with unified processing support
        local pipeline_stats=$(get_pipeline_stats)
        IFS=',' read -r completed failed running mito_fasta_files bam_files aligned_completed aligned_failed nonaligned_completed nonaligned_failed sam_dump_running fasterq_dump_running <<< "$pipeline_stats"
        
        # Detect processing mode
        local processing_mode="Sequential"
        local mode_color="${YELLOW}"
        if [[ $sam_dump_running -gt 0 && $fasterq_dump_running -gt 0 ]]; then
            processing_mode="Unified Parallel"
            mode_color="${GREEN}"
        elif [[ $sam_dump_running -gt 0 ]]; then
            processing_mode="Aligned Jobs"
            mode_color="${CYAN}"
        elif [[ $fasterq_dump_running -gt 0 ]]; then
            processing_mode="Non-aligned Jobs"
            mode_color="${YELLOW}"
        fi
        
        # Main status line
        echo -e "${timestamp} - ${mode_color}Mode: $processing_mode${NC} | ${GREEN}✓ $completed${NC} | ${RED}✗ $failed${NC} | ${YELLOW}⟳ $running${NC} | ${BLUE}Files: $mito_fasta_files${NC}"
        
        # Show detailed breakdown if we have job type information
        if [[ $aligned_completed -gt 0 || $aligned_failed -gt 0 || $nonaligned_completed -gt 0 || $nonaligned_failed -gt 0 ]]; then
            echo -e "  ${CYAN}Aligned:${NC} ✓ $aligned_completed, ✗ $aligned_failed | ${YELLOW}Non-aligned:${NC} ✓ $nonaligned_completed, ✗ $nonaligned_failed"
        fi
        
        # Show active processes breakdown
        if [[ $running -gt 0 ]]; then
            local process_details=""
            [[ $sam_dump_running -gt 0 ]] && process_details="${process_details}${CYAN}sam-dump: $sam_dump_running${NC} "
            [[ $fasterq_dump_running -gt 0 ]] && process_details="${process_details}${YELLOW}fasterq-dump: $fasterq_dump_running${NC} "
            
            if [[ -n "$process_details" ]]; then
                echo -e "  Active jobs: $process_details"
            else
                echo -e "  Active jobs: ${running} pipeline processes running"
            fi
        fi
        
        # Show unified processing indicator
        if [[ $sam_dump_running -gt 0 && $fasterq_dump_running -gt 0 ]]; then
            echo -e "  ${GREEN}🚀 UNIFIED PARALLEL PROCESSING ACTIVE${NC} - Maximum resource utilization"
        fi
        
        echo ""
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
    echo "timestamp,total_pipeline_processes,sam_dump_processes,fasterq_dump_processes,unified_mode" > "$LOG_FILE"
    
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
            
            # Also include pipeline stats in the output
            local pipeline_stats=$(get_pipeline_stats)
            IFS=',' read -r completed failed running mito_fasta_files bam_files aligned_completed aligned_failed nonaligned_completed nonaligned_failed sam_dump_running fasterq_dump_running <<< "$pipeline_stats"
            
            # Enhanced JSON output with pipeline statistics
            cat > "$METRICS_FILE" << EOF
{
    "timestamp": "$(date '+%Y-%m-%d %H:%M:%S')",
    "processing_mode": {
        "unified_parallel": $([ $sam_dump_running -gt 0 ] && [ $fasterq_dump_running -gt 0 ] && echo "true" || echo "false"),
        "simultaneous_job_types": $(( (sam_dump_running > 0 ? 1 : 0) + (fasterq_dump_running > 0 ? 1 : 0) )),
        "current_mode": "$([ $sam_dump_running -gt 0 ] && [ $fasterq_dump_running -gt 0 ] && echo "Unified Parallel" || ([ $sam_dump_running -gt 0 ] && echo "Aligned Jobs" || ([ $fasterq_dump_running -gt 0 ] && echo "Non-aligned Jobs" || echo "Idle")))"
    },
    "processes": {
        "total_pipeline": $running,
        "sam_dump_jobs": $sam_dump_running,
        "fasterq_dump_jobs": $fasterq_dump_running,
        "parallel_coordinators": $(ps aux | grep -E "parallel" | grep -v grep | wc -l),
        "alignment_tools": $(ps aux | grep -E "(bwa|minimap2|samtools)" | grep -v grep | wc -l)
    },
    "job_statistics": {
        "total_completed": $completed,
        "total_failed": $failed,
        "aligned_completed": $aligned_completed,
        "aligned_failed": $aligned_failed,
        "nonaligned_completed": $nonaligned_completed,
        "nonaligned_failed": $nonaligned_failed
    },
    "output_files": {
        "mito_sequences": $mito_fasta_files,
        "bam_files": $bam_files
    }
}
EOF
            cat "$METRICS_FILE"
            ;;
        *)
            echo "Enhanced Pipeline Monitor - Unified Parallel Processing Support"
            echo ""
            echo "Usage: $0 [display|api|stats] [port]"
            echo ""
            echo "Modes:"
            echo "  display - Interactive monitoring dashboard (default)"
            echo "            Shows unified processing status, job type breakdown,"
            echo "            and real-time statistics with enhanced visualization"
            echo "  api     - Start metrics API server on specified port"
            echo "            Provides JSON endpoint for external monitoring tools"
            echo "  stats   - Output current comprehensive stats and exit"
            echo "            Includes unified processing mode detection"
            echo ""
            echo "Features:"
            echo "  • Unified parallel processing detection"
            echo "  • Job type breakdown (aligned vs non-aligned)"
            echo "  • Real-time process monitoring"
            echo "  • Enhanced JSON metrics with processing mode info"
            echo "  • Color-coded status indicators"
            echo ""
            echo "Examples:"
            echo "  $0                    # Start interactive monitor"
            echo "  $0 api 8080          # Start API server on port 8080"
            echo "  $0 stats             # Get current status JSON"
            exit 1
            ;;
    esac
}

main "$@"
