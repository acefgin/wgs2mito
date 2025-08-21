#!/usr/bin/env bash
# Interactive Multi-Worker Orchestration Script for Mitochondrial Pipeline
# 
# This script provides an interactive interface to orchestrate parallel processing
# of SRR lists using multiple Docker containers with configurable resources.
#
# Author: AI Assistant
# Version: 1.0

set -euo pipefail

# Color and formatting setup
setup_colors() {
    export RED='\033[0;31m'
    export GREEN='\033[0;32m'
    export YELLOW='\033[1;33m'
    export BLUE='\033[0;34m'
    export PURPLE='\033[0;35m'
    export CYAN='\033[0;36m'
    export WHITE='\033[1;37m'
    export GRAY='\033[0;90m'
    export BRIGHT_RED='\033[1;31m'
    export BRIGHT_GREEN='\033[1;32m'
    export BRIGHT_YELLOW='\033[1;33m'
    export BRIGHT_BLUE='\033[1;34m'
    export BRIGHT_PURPLE='\033[1;35m'
    export BRIGHT_CYAN='\033[1;36m'
    export BRIGHT_WHITE='\033[1;37m'
    export NC='\033[0m' # No Color
    export BOLD='\033[1m'
    export DIM='\033[2m'
}

setup_colors

# Configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOYMENT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DOCKER_IMAGE="mito-pipeline-aws"
WORK_DIR="$DEPLOYMENT_DIR"

# Global variables
declare -a WORKER_PIDS=()
declare -a WORKER_NAMES=()
declare -a CHUNK_FILES=()
SELECTED_SRR_LIST=""
NUM_WORKERS=0
WORKERS_PER_CONTAINER=1
THREADS_PER_JOB=2
MONITORING_ENABLED=true
RESULTS_BASE_PATH=""

# Utility functions
print_header() {
    local title="$1"
    local width=70
    local border=$(printf "%-${width}s" "" | tr ' ' '=')
    echo -e "\n${CYAN}$border${NC}"
    echo -e "${CYAN}${BOLD}  $title${NC}"
    echo -e "${CYAN}$border${NC}"
}

print_section() {
    local title="$1"
    echo -e "\n${BLUE}${BOLD}$title${NC}"
    echo -e "${BLUE}$(printf "%-50s" "" | tr ' ' '-')${NC}"
}

print_info() {
    echo -e "${BLUE}ℹ${NC}  $1"
}

print_success() {
    echo -e "${GREEN}✓${NC}  $1"
}

print_warning() {
    echo -e "${YELLOW}⚠${NC}  $1"
}

print_error() {
    echo -e "${RED}✗${NC}  $1"
}

# Function to discover available SRR lists
discover_srr_lists() {
    local data_dir="$DEPLOYMENT_DIR/data"
    local project_data_dir="$DEPLOYMENT_DIR/../data"
    
    echo -e "\n${BOLD}📂 Available SRR Lists:${NC}"
    echo
    
    local count=1
    declare -a found_lists=()
    
    # Check deployment/data directory
    if [[ -d "$data_dir" ]]; then
        while IFS= read -r -d '' file; do
            local basename=$(basename "$file")
            echo -e "${GREEN}[$count]${NC} $basename ${GRAY}(deployment/data/)${NC}"
            found_lists+=("$file")
            ((count++))
        done < <(find "$data_dir" -name "*.txt" -type f -print0 2>/dev/null | sort -z)
    fi
    
    # Check project data directory
    if [[ -d "$project_data_dir" ]]; then
        while IFS= read -r -d '' file; do
            local basename=$(basename "$file")
            echo -e "${GREEN}[$count]${NC} $basename ${GRAY}(../data/)${NC}"
            found_lists+=("$file")
            ((count++))
        done < <(find "$project_data_dir" -name "*.txt" -type f -print0 2>/dev/null | sort -z)
    fi
    
    if [[ ${#found_lists[@]} -eq 0 ]]; then
        print_warning "No SRR list files found in deployment/data/ or ../data/"
        echo -e "${GRAY}Expected files: *.txt with one SRR per line${NC}"
        return 1
    fi
    
    echo -e "${GREEN}[c]${NC} Custom file path"
    echo -e "${GREEN}[q]${NC} Quit"
    echo
    
    # Store found lists in global array for selection
    SRR_LISTS=("${found_lists[@]}")
    return 0
}

# Function to select SRR list
select_srr_list() {
    while true; do
        if ! discover_srr_lists; then
            read -p "Enter path to SRR list file: " custom_path
            if [[ -f "$custom_path" ]]; then
                SELECTED_SRR_LIST="$custom_path"
                break
            else
                print_error "File not found: $custom_path"
                continue
            fi
        fi
        
        read -p "Select SRR list [1-${#SRR_LISTS[@]}/c/q]: " choice
        
        case "$choice" in
            q|Q)
                echo "Goodbye!"
                exit 0
                ;;
            c|C)
                read -p "Enter path to SRR list file: " custom_path
                if [[ -f "$custom_path" ]]; then
                    SELECTED_SRR_LIST="$custom_path"
                    break
                else
                    print_error "File not found: $custom_path"
                    continue
                fi
                ;;
            [0-9]*)
                if [[ "$choice" -ge 1 && "$choice" -le "${#SRR_LISTS[@]}" ]]; then
                    SELECTED_SRR_LIST="${SRR_LISTS[$((choice-1))]}"
                    break
                else
                    print_error "Invalid selection. Please choose 1-${#SRR_LISTS[@]}"
                fi
                ;;
            *)
                print_error "Invalid input. Please enter a number, 'c', or 'q'"
                ;;
        esac
    done
    
    # Display selected file info
    local total_srrs=$(wc -l < "$SELECTED_SRR_LIST")
    print_success "Selected: $(basename "$SELECTED_SRR_LIST") (${total_srrs} SRRs)"
    
    # Show first few SRRs as preview
    echo -e "\n${DIM}Preview (first 5 SRRs):${NC}"
    head -5 "$SELECTED_SRR_LIST" | sed 's/^/  /'
    if [[ $total_srrs -gt 5 ]]; then
        echo -e "  ${GRAY}... and $((total_srrs - 5)) more${NC}"
    fi
}

# Function to configure workers
configure_workers() {
    local total_srrs=$(wc -l < "$SELECTED_SRR_LIST")
    
    print_section "🔧 Worker Configuration"
    
    echo -e "${BOLD}Total SRRs to process:${NC} ${CYAN}$total_srrs${NC}"
    echo
    
    # Suggest optimal worker count
    local suggested_workers
    if [[ $total_srrs -le 5 ]]; then
        suggested_workers=$total_srrs
    elif [[ $total_srrs -le 20 ]]; then
        suggested_workers=4
    elif [[ $total_srrs -le 50 ]]; then
        suggested_workers=6
    elif [[ $total_srrs -le 100 ]]; then
        suggested_workers=8
    else
        suggested_workers=10
    fi
    
    # Get number of workers
    while true; do
        read -p "Number of parallel workers [suggested: $suggested_workers]: " input
        if [[ -z "$input" ]]; then
            NUM_WORKERS=$suggested_workers
            break
        elif [[ "$input" =~ ^[1-9][0-9]*$ ]] && [[ "$input" -le "$total_srrs" ]]; then
            NUM_WORKERS=$input
            break
        else
            print_error "Please enter a valid number (1-$total_srrs)"
        fi
    done
    
    # Get threads per job
    while true; do
        read -p "Threads per job [default: 2]: " input
        if [[ -z "$input" ]]; then
            THREADS_PER_JOB=2
            break
        elif [[ "$input" =~ ^[1-9][0-9]*$ ]] && [[ "$input" -le 8 ]]; then
            THREADS_PER_JOB=$input
            break
        else
            print_error "Please enter a valid number (1-8)"
        fi
    done
    
    # Calculate SRRs per worker
    local srrs_per_worker=$((total_srrs / NUM_WORKERS))
    local remainder=$((total_srrs % NUM_WORKERS))
    
    echo
    print_info "Configuration Summary:"
    echo -e "  ${BOLD}Workers:${NC} $NUM_WORKERS"
    echo -e "  ${BOLD}SRRs per worker:${NC} ~$srrs_per_worker ($remainder workers get +1 SRR)"
    echo -e "  ${BOLD}Threads per job:${NC} $THREADS_PER_JOB"
    echo -e "  ${BOLD}Total CPU cores used:${NC} ~$((NUM_WORKERS * THREADS_PER_JOB))"
    echo
    
    # Ask for confirmation
    read -p "Proceed with this configuration? [Y/n]: " confirm
    if [[ "$confirm" =~ ^[Nn] ]]; then
        configure_workers
    fi
}

# Function to split SRR list into chunks
split_srr_list() {
    print_section "📂 Preparing Data Chunks"
    
    local total_srrs=$(wc -l < "$SELECTED_SRR_LIST")
    local chunk_size=$((total_srrs / NUM_WORKERS))
    local remainder=$((total_srrs % NUM_WORKERS))
    
    # Create chunks directory
    local chunks_dir="$WORK_DIR/data/chunks"
    mkdir -p "$chunks_dir"
    
    # Clean old chunks
    rm -f "$chunks_dir"/chunk_*.txt
    
    # Split the file
    local basename=$(basename "$SELECTED_SRR_LIST" .txt)
    cd "$chunks_dir"
    split -l "$chunk_size" "$SELECTED_SRR_LIST" "${basename}_chunk_"
    
    # Handle remainder by adding extra SRRs to first few chunks
    if [[ $remainder -gt 0 ]]; then
        local chunk_files=(${basename}_chunk_*)
        local extra_lines_file=$(mktemp)
        tail -n "$remainder" "$SELECTED_SRR_LIST" > "$extra_lines_file"
        
        for ((i=0; i<remainder; i++)); do
            if [[ $i -lt ${#chunk_files[@]} ]]; then
                sed -n "$((i+1))p" "$extra_lines_file" >> "${chunk_files[i]}"
            fi
        done
        rm "$extra_lines_file"
    fi
    
    # Rename chunks to .txt extension and store paths
    CHUNK_FILES=()
    local i=1
    for chunk in ${basename}_chunk_*; do
        local new_name="${basename}_chunk_${i}.txt"
        mv "$chunk" "$new_name"
        CHUNK_FILES+=("$chunks_dir/$new_name")
        local chunk_count=$(wc -l < "$new_name")
        print_success "Chunk $i: $new_name ($chunk_count SRRs)"
        ((i++))
    done
    
    cd "$WORK_DIR"
}

# Function to start workers
start_workers() {
    print_section "🚀 Starting Workers"
    
    # Create results directories
    mkdir -p "$RESULTS_BASE_PATH"
    
    # Create symlink for easy access from deployment directory (only if using /mnt/data1)
    if [[ "$RESULTS_BASE_PATH" == "/mnt/data1/mito_results" ]] && [[ ! -L "$WORK_DIR/results" ]]; then
        ln -sf "$RESULTS_BASE_PATH" "$WORK_DIR/results"
    fi
    
    WORKER_PIDS=()
    WORKER_NAMES=()
    
    for ((i=1; i<=NUM_WORKERS; i++)); do
        local worker_name="mito-worker-${i}"
        local chunk_file="${CHUNK_FILES[$((i-1))]}"
        local results_dir="$RESULTS_BASE_PATH/worker-${i}"
        
        mkdir -p "$results_dir"
        
        print_info "Starting $worker_name with $(basename "$chunk_file")..."
        
        # Start container in background with optimized storage settings
        local container_id=$(docker run -d --rm \
            --name "$worker_name" \
            -v "$WORK_DIR/data:/data:ro" \
            -v "$results_dir:/pipeline/results:rw" \
            -v /mnt/data1:/mnt/data1:rw \
            -v /tmp:/tmp:rw \
            --tmpfs /tmp/sra-cache:rw,noexec,nosuid,size=100M \
            -e PARALLEL_JOBS=1 \
            -e THREADS_PER_JOB="$THREADS_PER_JOB" \
            -e WORKER_ID="$i" \
            -e SRA_DISABLE_CACHE=1 \
            -e VDB_CONFIG_NO_USER_SETTINGS=1 \
            -e NCBI_SETTINGS="" \
            -e TMPDIR="/mnt/data1/tmp" \
            -e TMP="/mnt/data1/tmp" \
            -e TEMP="/mnt/data1/tmp" \
            "$DOCKER_IMAGE" process "/data/chunks/$(basename "$chunk_file")")
        
        WORKER_NAMES+=("$worker_name")
        
        print_success "$worker_name started (ID: ${container_id:0:12})"
    done
    
    echo
    print_success "All $NUM_WORKERS workers started successfully!"
}

# Function to get current processing SRR from worker logs
get_current_srr() {
    local worker_name="$1"
    local current_srr=""
    
    if docker ps --format "{{.Names}}" | grep -q "$worker_name"; then
        # Look for the current SRR being processed
        current_srr=$(docker logs "$worker_name" 2>/dev/null | grep -E "PROCESSING.*DRR|PROCESSING.*SRR" | tail -1 | sed -n 's/.*PROCESSING[[:space:]]*\([DS]RR[0-9]*\).*/\1/p')
        
        if [[ -z "$current_srr" ]]; then
            # Fallback: look for any SRR mention in recent logs
            current_srr=$(docker logs "$worker_name" 2>/dev/null | grep -oE '[DS]RR[0-9]+' | tail -1)
        fi
    fi
    
    echo "$current_srr"
}

# Function to get processing progress from worker logs
get_worker_progress() {
    local worker_name="$1"
    local progress_info=""
    local total_srrs=0
    local completed_srrs=0
    local current_step=""
    
    if docker ps --format "{{.Names}}" | grep -q "$worker_name"; then
        # Get the chunk file info to determine total SRRs for this worker
        local worker_num=$(echo "$worker_name" | sed 's/mito-worker-//')
        local chunk_file="${CHUNK_FILES[$((worker_num-1))]}"
        if [[ -f "$chunk_file" ]]; then
            total_srrs=$(wc -l < "$chunk_file" 2>/dev/null || echo "0")
        fi
        
        # Count completed SRRs by looking for SUCCESS messages
        completed_srrs=$(docker logs "$worker_name" 2>/dev/null | grep -c "SUCCESS.*complete pipeline" || echo "0")
        
        # Get current processing step
        current_step=$(docker logs "$worker_name" 2>/dev/null | grep -E "(Extracting mitochondrial|sam-dump|fasterq-dump|Sorting BAM|Converting BAM)" | tail -1 | sed 's/.*●[[:space:]]*//' | cut -c1-40)
        
        # Get any error count
        local error_count=$(docker logs "$worker_name" 2>/dev/null | grep -c "ERROR\|FAILED" || echo "0")
        
        progress_info="${completed_srrs}/${total_srrs}"
        if [[ -n "$current_step" ]]; then
            progress_info="${progress_info} | ${current_step}"
        fi
        if [[ "$error_count" -gt 0 ]]; then
            progress_info="${progress_info} | ${error_count} errors"
        fi
    fi
    
    echo "$progress_info"
}

# Function to get container resource usage
get_container_stats() {
    local worker_name="$1"
    local cpu_usage=""
    local mem_usage=""
    
    if docker ps --format "{{.Names}}" | grep -q "$worker_name"; then
        # Get CPU and memory usage (requires docker stats, but we'll do it briefly)
        local stats=$(timeout 2 docker stats "$worker_name" --no-stream --format "table {{.CPUPerc}}\t{{.MemUsage}}" 2>/dev/null | tail -1)
        if [[ -n "$stats" ]]; then
            cpu_usage=$(echo "$stats" | awk '{print $1}')
            mem_usage=$(echo "$stats" | awk '{print $2}' | cut -d'/' -f1)
        fi
    fi
    
    if [[ -n "$cpu_usage" && -n "$mem_usage" ]]; then
        echo "CPU: $cpu_usage | RAM: $mem_usage"
    else
        echo "Stats unavailable"
    fi
}

# Enhanced function to monitor workers
monitor_workers() {
    print_section "📊 Enhanced Worker Monitoring"
    
    echo -e "${BOLD}Press Ctrl+C to stop monitoring (workers will continue)${NC}"
    echo -e "${DIM}Tip: Workers run independently - stopping monitoring won't stop processing${NC}"
    echo
    
    trap 'echo -e "\n${YELLOW}📱 Monitoring stopped. Workers continue running in background.${NC}"; echo -e "${CYAN}💡 To check status later, run: docker ps | grep mito-worker${NC}"; return' INT
    
    local start_time=$(date +%s)
    local refresh_count=0
    
    while true; do
        clear
        
        # Header with dynamic info
        local current_time=$(date '+%H:%M:%S')
        local elapsed_time=$(( $(date +%s) - start_time ))
        local elapsed_formatted=$(printf "%02d:%02d:%02d" $((elapsed_time/3600)) $(((elapsed_time%3600)/60)) $((elapsed_time%60)))
        
        echo -e "═══════════════════════════════════════════════════════════════════════════"
        echo -e "${CYAN}🧬 Mitochondrial Pipeline - Enhanced Worker Monitoring${NC}"
        echo -e "═══════════════════════════════════════════════════════════════════════════"
        echo -e "${BOLD}📄 File:${NC} $(basename "$SELECTED_SRR_LIST") ${BOLD}| 👥 Workers:${NC} $NUM_WORKERS ${BOLD}| ⏱️  Elapsed:${NC} $elapsed_formatted ${BOLD}| 🕐 Time:${NC} $current_time"
        echo -e "${BOLD}💾 Results:${NC} $RESULTS_BASE_PATH"
        echo
        
        local all_completed=true
        local running_count=0
        local completed_count=0
        local failed_count=0
        local total_completed_srrs=0
        local total_srrs_all_workers=0
        
        # Calculate total SRRs across all workers
        for chunk_file in "${CHUNK_FILES[@]}"; do
            if [[ -f "$chunk_file" ]]; then
                total_srrs_all_workers=$((total_srrs_all_workers + $(wc -l < "$chunk_file" 2>/dev/null || echo "0")))
            fi
        done
        
        echo -e "${BOLD}Worker Status Overview:${NC}"
        echo -e "┌─────────────┬─────────────┬──────────────────┬─────────────────────────────────────┬─────────────────────┐"
        echo -e "│ Worker      │ Status      │ Current SRR      │ Progress & Step                     │ Resources           │"
        echo -e "├─────────────┼─────────────┼──────────────────┼─────────────────────────────────────┼─────────────────────┤"
        
        for worker_name in "${WORKER_NAMES[@]}"; do
            local status_icon=""
            local status_text=""
            local status_color=""
            
            # Determine worker status
            if docker ps --format "{{.Names}}" | grep -q "$worker_name"; then
                status_icon="🔄"
                status_text="Running"
                status_color="${GREEN}"
                all_completed=false
                ((running_count++))
            elif docker ps -a --format "table {{.Names}}\t{{.Status}}" | grep -q "$worker_name.*Exited (0)"; then
                status_icon="✅"
                status_text="Completed"
                status_color="${BRIGHT_GREEN}"
                ((completed_count++))
            elif docker ps -a --format "table {{.Names}}\t{{.Status}}" | grep -q "$worker_name.*Exited"; then
                status_icon="❌"
                status_text="Failed"
                status_color="${RED}"
                ((failed_count++))
            else
                status_icon="❓"
                status_text="Unknown"
                status_color="${YELLOW}"
                all_completed=false
            fi
            
            # Get detailed info
            local current_srr=$(get_current_srr "$worker_name")
            local progress_info=$(get_worker_progress "$worker_name")
            local resource_stats=$(get_container_stats "$worker_name")
            
            # Count completed SRRs for this worker
            if docker ps -a --format "{{.Names}}" | grep -q "$worker_name"; then
                local worker_completed=$(docker logs "$worker_name" 2>/dev/null | grep -c "SUCCESS.*complete pipeline" || echo "0")
                total_completed_srrs=$((total_completed_srrs + worker_completed))
            fi
            
            # Format display
            local worker_display=$(printf "%-11s" "$worker_name")
            local status_display=$(printf "${status_color}%s %-9s${NC}" "$status_icon" "$status_text")
            local srr_display=$(printf "%-16s" "${current_srr:-"Waiting..."}")
            local progress_display=$(printf "%-35s" "${progress_info:-"Initializing..."}")
            local resource_display=$(printf "%-19s" "${resource_stats}")
            
            echo -e "│ $worker_display │ $status_display │ $srr_display │ $progress_display │ $resource_display │"
        done
        
        echo -e "└─────────────┴─────────────┴──────────────────┴─────────────────────────────────────┴─────────────────────┘"
        echo
        
        # Summary statistics
        echo -e "${BOLD}📊 Overall Progress:${NC}"
        local overall_progress_percent=0
        if [[ $total_srrs_all_workers -gt 0 ]]; then
            overall_progress_percent=$((total_completed_srrs * 100 / total_srrs_all_workers))
        fi
        
        echo -e "   ${BOLD}🎯 SRRs Completed:${NC} ${BRIGHT_GREEN}$total_completed_srrs${NC}/${BRIGHT_BLUE}$total_srrs_all_workers${NC} (${BRIGHT_CYAN}${overall_progress_percent}%${NC})"
        echo -e "   ${BOLD}👥 Workers:${NC} ${GREEN}$running_count running${NC} | ${BRIGHT_GREEN}$completed_count completed${NC} | ${RED}$failed_count failed${NC}"
        
        # Progress bar
        local bar_width=50
        local filled_width=$((overall_progress_percent * bar_width / 100))
        local empty_width=$((bar_width - filled_width))
        local progress_bar="["
        for ((i=0; i<filled_width; i++)); do progress_bar+="█"; done
        for ((i=0; i<empty_width; i++)); do progress_bar+="░"; done
        progress_bar+="]"
        
        echo -e "   ${BOLD}Progress:${NC} ${CYAN}$progress_bar${NC} ${BRIGHT_CYAN}${overall_progress_percent}%${NC}"
        
        # Estimated completion time
        if [[ $total_completed_srrs -gt 0 && $elapsed_time -gt 60 ]]; then
            local elapsed_minutes=$((elapsed_time / 60))
            if [[ $elapsed_minutes -gt 0 ]]; then
                # Use bash arithmetic for rate calculation (fallback if bc not available)
                local rate=$((total_completed_srrs * 100 / elapsed_minutes))
                local rate_display=$(printf "%.1f" "$(echo "scale=1; $rate / 100" | bc -l 2>/dev/null || echo "$((rate / 100))")")
                local remaining_srrs=$((total_srrs_all_workers - total_completed_srrs))
                
                if [[ $rate -gt 0 && $remaining_srrs -gt 0 ]]; then
                    local eta_minutes=$((remaining_srrs * elapsed_minutes / total_completed_srrs))
                    local eta_formatted=$(printf "%02d:%02d" $((eta_minutes/60)) $((eta_minutes%60)))
                    echo -e "   ${BOLD}⏱️  Rate:${NC} ${CYAN}${rate_display} SRRs/min${NC} | ${BOLD}ETA:${NC} ${CYAN}~${eta_formatted}${NC}"
                fi
            fi
        fi
        
        echo
        
        # Recent activity log
        echo -e "${BOLD}📝 Recent Activity:${NC}"
        echo -e "┌────────────────────────────────────────────────────────────────────────────────────┐"
        
        local activity_lines=0
        for worker_name in "${WORKER_NAMES[@]}"; do
            if docker ps --format "{{.Names}}" | grep -q "$worker_name" && [[ $activity_lines -lt 3 ]]; then
                local recent_log=$(docker logs "$worker_name" 2>/dev/null | grep -E "(SUCCESS|PROCESSING|ERROR|Progress)" | tail -1)
                if [[ -n "$recent_log" ]]; then
                    local timestamp=$(echo "$recent_log" | grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}' | head -1)
                    local clean_log=$(echo "$recent_log" | sed 's/.*\]//' | sed 's/^[[:space:]]*//' | cut -c1-75)
                    echo -e "│ ${DIM}${timestamp:-$(date '+%H:%M:%S')}${NC} ${worker_name}: ${clean_log}... │"
                    ((activity_lines++))
                fi
            fi
        done
        
        if [[ $activity_lines -eq 0 ]]; then
            echo -e "│ ${DIM}No recent activity...${NC}                                                          │"
        fi
        
        echo -e "└────────────────────────────────────────────────────────────────────────────────────┘"
        
        if [[ "$all_completed" == true ]]; then
            echo
            print_success "🎉 All workers completed processing!"
            echo -e "${BRIGHT_GREEN}🏁 Total processing time: $elapsed_formatted${NC}"
            echo -e "${CYAN}📋 Check results summary below...${NC}"
            break
        fi
        
        echo
        echo -e "${GRAY}🔄 Auto-refreshing in 5 seconds... (refresh #$((++refresh_count)))${NC}"
        echo -e "${DIM}Press Ctrl+C to stop monitoring${NC}"
        sleep 5
    done
    
    trap - INT
}

# Function to show results
show_results() {
    print_section "📋 Processing Results"
    
    local total_success=0
    local total_failed=0
    
    for ((i=1; i<=NUM_WORKERS; i++)); do
        local worker_name="mito-worker-${i}"
        local results_dir="$RESULTS_BASE_PATH/worker-${i}"
        
        echo -e "${BOLD}Worker $i Results:${NC}"
        
        if [[ -d "$results_dir/bam" ]]; then
            local bam_count=$(find "$results_dir/bam" -name "*.bam" 2>/dev/null | wc -l)
            local fasta_count=$(find "$results_dir/mito_fasta" -name "*.fasta" 2>/dev/null | wc -l)
            
            echo -e "  ${GREEN}✓${NC} BAM files: $bam_count"
            echo -e "  ${GREEN}✓${NC} FASTA files: $fasta_count"
            
            total_success=$((total_success + bam_count))
        else
            echo -e "  ${RED}✗${NC} No results directory found"
        fi
        
        # Check for error logs
        if [[ -f "$results_dir/processing_errors.log" ]]; then
            local error_count=$(grep -c "ERROR" "$results_dir/processing_errors.log" 2>/dev/null || echo "0")
            if [[ $error_count -gt 0 ]]; then
                echo -e "  ${YELLOW}⚠${NC} Errors: $error_count (see $results_dir/processing_errors.log)"
                total_failed=$((total_failed + error_count))
            fi
        fi
        echo
    done
    
    echo -e "${BOLD}Overall Summary:${NC}"
    echo -e "  ${GREEN}✓${NC} Successfully processed: $total_success SRRs"
    if [[ $total_failed -gt 0 ]]; then
        echo -e "  ${RED}✗${NC} Failed: $total_failed SRRs"
    fi
    echo -e "  ${BLUE}📂${NC} Results location: $RESULTS_BASE_PATH/"
    if [[ "$RESULTS_BASE_PATH" == "/mnt/data1/mito_results" ]]; then
        echo -e "  ${BLUE}📂${NC} Symlink access: $WORK_DIR/results/"
    fi
}

# Function to cleanup
cleanup_workers() {
    print_section "🧹 Cleanup"
    
    echo "Stopping any running workers..."
    for worker_name in "${WORKER_NAMES[@]}"; do
        if docker ps --format "{{.Names}}" | grep -q "$worker_name"; then
            docker stop "$worker_name" >/dev/null 2>&1 && print_success "Stopped $worker_name" || print_warning "Could not stop $worker_name"
        fi
    done
    
    # Offer to clean up chunk files
    read -p "Clean up temporary chunk files? [Y/n]: " cleanup_chunks
    if [[ ! "$cleanup_chunks" =~ ^[Nn] ]]; then
        rm -rf "$WORK_DIR/data/chunks"
        print_success "Cleaned up chunk files"
    fi
    
    # Offer storage optimization
    echo
    read -p "Run storage optimization to free up /dev/root space? [Y/n]: " run_optimization
    if [[ ! "$run_optimization" =~ ^[Nn] ]]; then
        if [[ -f "$SCRIPT_DIR/storage_optimization.sh" ]]; then
            print_info "Running storage optimization..."
            "$SCRIPT_DIR/storage_optimization.sh" --yes
        else
            print_warning "Storage optimization script not found at $SCRIPT_DIR/storage_optimization.sh"
        fi
    fi
}

# Main orchestration function
main() {
    print_header "🧬 Interactive Multi-Worker Pipeline Orchestrator"
    
    echo -e "${BOLD}Welcome!${NC} This tool helps you run parallel mitochondrial sequence"
    echo -e "processing using multiple Docker containers."
    echo
    
    # Check prerequisites
    if ! command -v docker >/dev/null 2>&1; then
        print_error "Docker is not installed or not in PATH"
        exit 1
    fi
    
    if ! docker images | grep -q "$DOCKER_IMAGE"; then
        print_warning "Docker image '$DOCKER_IMAGE' not found"
        read -p "Build it now? [Y/n]: " build_image
        if [[ ! "$build_image" =~ ^[Nn] ]]; then
            cd "$WORK_DIR"
            docker build -t "$DOCKER_IMAGE" -f docker/Dockerfile .
        else
            print_error "Cannot proceed without Docker image"
            exit 1
        fi
    fi
    
    # Check and prepare results directory
    print_section "💾 Storage Configuration"
    
    if [[ ! -d "/mnt/data1" ]]; then
        print_warning "/mnt/data1 directory not found"
        print_info "Using fallback results directory in deployment folder"
        RESULTS_BASE_PATH="$WORK_DIR/results"
    else
        print_success "Using /mnt/data1 for results storage"
        RESULTS_BASE_PATH="/mnt/data1/mito_results"
        print_info "Results will be stored at: $RESULTS_BASE_PATH"
        # Check available space
        local available_space=$(df -h /mnt/data1 | tail -1 | awk '{print $4}')
        print_info "Available space: $available_space"
    fi
    echo

    # Interactive workflow
    select_srr_list
    configure_workers
    split_srr_list
    start_workers
    
    # Ask if user wants monitoring
    read -p "Start real-time monitoring? [Y/n]: " start_monitoring
    if [[ ! "$start_monitoring" =~ ^[Nn] ]]; then
        monitor_workers
    else
        echo
        print_info "Workers are running in background. You can monitor them with:"
        echo -e "  ${CYAN}docker ps${NC}"
        echo -e "  ${CYAN}docker logs mito-worker-1${NC} (replace with worker name)"
        echo
        print_info "When ready, run this script again to see results or cleanup."
    fi
    
    show_results
    cleanup_workers
    
    print_success "Pipeline orchestration completed!"
}

# Handle script interruption
trap cleanup_workers EXIT

# Run main function if script is executed directly
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi

