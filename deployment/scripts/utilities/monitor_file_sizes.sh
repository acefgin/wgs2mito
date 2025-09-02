#!/bin/bash

# File Size Monitor Script
# Monitors file size changes in /mnt/data/results/ directory
# Author: Generated for rodent_mt_seq project

set -euo pipefail

# Configuration
TARGET_DIR="/mnt/data/results"
LOG_DIR="/tmp/file_monitor"
TIMESTAMP_FORMAT="%Y-%m-%d %H:%M:%S"
DEFAULT_INTERVAL=30  # seconds
MIN_CHANGE_THRESHOLD=1024  # bytes (1KB)

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
PURPLE='\033[0;35m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Usage function
usage() {
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Monitor file size changes in $TARGET_DIR"
    echo ""
    echo "Options:"
    echo "  -i, --interval SECONDS    Monitoring interval (default: $DEFAULT_INTERVAL)"
    echo "  -l, --log-file FILE       Log file path (default: auto-generated)"
    echo "  -t, --threshold BYTES     Minimum change threshold in bytes (default: $MIN_CHANGE_THRESHOLD)"
    echo "  -o, --output FORMAT       Output format: table|json|csv (default: table)"
    echo "  -c, --continuous          Run continuously (default: single check)"
    echo "  -s, --summary             Show summary statistics"
    echo "  -h, --help               Show this help message"
    echo ""
    echo "Examples:"
    echo "  $0                        # Single check with default settings"
    echo "  $0 -c -i 60              # Continuous monitoring every 60 seconds"
    echo "  $0 -o json -s            # JSON output with summary"
    echo "  $0 -t 10485760           # Only show changes >= 10MB"
}

# Initialize variables
INTERVAL=$DEFAULT_INTERVAL
LOG_FILE=""
THRESHOLD=$MIN_CHANGE_THRESHOLD
OUTPUT_FORMAT="table"
CONTINUOUS=false
SHOW_SUMMARY=false

# Parse command line arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        -i|--interval)
            INTERVAL="$2"
            shift 2
            ;;
        -l|--log-file)
            LOG_FILE="$2"
            shift 2
            ;;
        -t|--threshold)
            THRESHOLD="$2"
            shift 2
            ;;
        -o|--output)
            OUTPUT_FORMAT="$2"
            shift 2
            ;;
        -c|--continuous)
            CONTINUOUS=true
            shift
            ;;
        -s|--summary)
            SHOW_SUMMARY=true
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1"
            usage
            exit 1
            ;;
    esac
done

# Validate output format
if [[ ! "$OUTPUT_FORMAT" =~ ^(table|json|csv)$ ]]; then
    echo -e "${RED}Error: Invalid output format. Use 'table', 'json', or 'csv'${NC}"
    exit 1
fi

# Create log directory
mkdir -p "$LOG_DIR"

# Set default log file if not specified
if [[ -z "$LOG_FILE" ]]; then
    LOG_FILE="$LOG_DIR/size_monitor_$(date +%Y%m%d_%H%M%S).log"
fi

# Function to get current timestamp
get_timestamp() {
    date +"$TIMESTAMP_FORMAT"
}

# Function to convert bytes to human readable format
bytes_to_human() {
    local bytes=$1
    if (( bytes >= 1073741824 )); then
        printf "%.2fG" $(echo "scale=2; $bytes / 1073741824" | bc -l)
    elif (( bytes >= 1048576 )); then
        printf "%.2fM" $(echo "scale=2; $bytes / 1048576" | bc -l)
    elif (( bytes >= 1024 )); then
        printf "%.2fK" $(echo "scale=2; $bytes / 1024" | bc -l)
    else
        printf "%dB" $bytes
    fi
}

# Function to get directory sizes in bytes
get_dir_sizes() {
    # Use sudo du to get sizes, then parse the output
    sudo du -b "$TARGET_DIR" 2>/dev/null | while read -r size path; do
        # Skip the total line (last line)
        if [[ "$path" != "$TARGET_DIR" ]]; then
            echo "$size|$path"
        fi
    done | sort -k2
}

# Function to calculate size difference
calculate_diff() {
    local old_size=$1
    local new_size=$2
    echo $((new_size - old_size))
}

# Function to format output as table
format_table() {
    local timestamp=$1
    local changes_file=$2
    
    echo -e "\n${BLUE}=== File Size Monitor Report - $timestamp ===${NC}"
    printf "%-50s %-12s %-12s %-15s\n" "Directory" "Previous" "Current" "Change"
    printf "%-50s %-12s %-12s %-15s\n" "$(printf '%.0s-' {1..50})" "$(printf '%.0s-' {1..12})" "$(printf '%.0s-' {1..12})" "$(printf '%.0s-' {1..15})"
    
    while IFS='|' read -r path prev_size curr_size diff_bytes; do
        local prev_human=$(bytes_to_human $prev_size)
        local curr_human=$(bytes_to_human $curr_size)
        local diff_human=$(bytes_to_human ${diff_bytes#-})  # Remove negative sign for display
        
        # Color code the change
        local color=""
        if (( diff_bytes > 0 )); then
            color=$GREEN
            diff_human="+$diff_human"
        elif (( diff_bytes < 0 )); then
            color=$RED
            diff_human="-$diff_human"
        else
            color=$NC
            diff_human="0B"
        fi
        
        printf "%-50s %-12s %-12s ${color}%-15s${NC}\n" \
            "$(basename "$path")" "$prev_human" "$curr_human" "$diff_human"
    done < "$changes_file"
}

# Function to format output as JSON
format_json() {
    local timestamp=$1
    local changes_file=$2
    
    echo "{"
    echo "  \"timestamp\": \"$timestamp\","
    echo "  \"target_directory\": \"$TARGET_DIR\","
    echo "  \"changes\": ["
    
    local first=true
    while IFS='|' read -r path prev_size curr_size diff_bytes; do
        if [[ "$first" == "false" ]]; then
            echo ","
        fi
        first=false
        
        echo "    {"
        echo "      \"path\": \"$path\","
        echo "      \"previous_size_bytes\": $prev_size,"
        echo "      \"current_size_bytes\": $curr_size,"
        echo "      \"change_bytes\": $diff_bytes,"
        echo "      \"previous_size_human\": \"$(bytes_to_human $prev_size)\","
        echo "      \"current_size_human\": \"$(bytes_to_human $curr_size)\","
        echo "      \"change_human\": \"$(bytes_to_human ${diff_bytes#-})\""
        echo -n "    }"
    done < "$changes_file"
    
    echo ""
    echo "  ]"
    echo "}"
}

# Function to format output as CSV
format_csv() {
    local timestamp=$1
    local changes_file=$2
    
    echo "timestamp,path,previous_size_bytes,current_size_bytes,change_bytes,previous_size_human,current_size_human,change_human"
    
    while IFS='|' read -r path prev_size curr_size diff_bytes; do
        echo "$timestamp,\"$path\",$prev_size,$curr_size,$diff_bytes,\"$(bytes_to_human $prev_size)\",\"$(bytes_to_human $curr_size)\",\"$(bytes_to_human ${diff_bytes#-})\""
    done < "$changes_file"
}

# Function to show summary statistics
show_summary() {
    local changes_file=$1
    local total_dirs=0
    local increased=0
    local decreased=0
    local unchanged=0
    local total_increase=0
    local total_decrease=0
    
    while IFS='|' read -r path prev_size curr_size diff_bytes; do
        ((total_dirs++))
        if (( diff_bytes > 0 )); then
            ((increased++))
            total_increase=$((total_increase + diff_bytes))
        elif (( diff_bytes < 0 )); then
            ((decreased++))
            total_decrease=$((total_decrease + diff_bytes))
        else
            ((unchanged++))
        fi
    done < "$changes_file"
    
    echo -e "\n${PURPLE}=== Summary Statistics ===${NC}"
    echo "Total directories monitored: $total_dirs"
    echo -e "Increased in size: ${GREEN}$increased${NC}"
    echo -e "Decreased in size: ${RED}$decreased${NC}"
    echo "Unchanged: $unchanged"
    if (( total_increase > 0 )); then
        echo -e "Total size increase: ${GREEN}$(bytes_to_human $total_increase)${NC}"
    fi
    if (( total_decrease < 0 )); then
        echo -e "Total size decrease: ${RED}$(bytes_to_human ${total_decrease#-})${NC}"
    fi
}

# Function to perform a single monitoring check
perform_check() {
    local current_time=$(get_timestamp)
    local current_sizes_file=$(mktemp)
    local previous_sizes_file="$LOG_DIR/previous_sizes.tmp"
    local changes_file=$(mktemp)
    
    echo "[$current_time] Checking directory sizes..." | tee -a "$LOG_FILE"
    
    # Get current sizes
    get_dir_sizes > "$current_sizes_file"
    
    # If this is the first run, just save current sizes
    if [[ ! -f "$previous_sizes_file" ]]; then
        echo "[$current_time] First run - establishing baseline" | tee -a "$LOG_FILE"
        cp "$current_sizes_file" "$previous_sizes_file"
        
        if [[ "$OUTPUT_FORMAT" == "table" ]]; then
            echo -e "\n${BLUE}=== Initial Directory Sizes - $current_time ===${NC}"
            printf "%-50s %-12s\n" "Directory" "Size"
            printf "%-50s %-12s\n" "$(printf '%.0s-' {1..50})" "$(printf '%.0s-' {1..12})"
            while IFS='|' read -r size path; do
                printf "%-50s %-12s\n" "$(basename "$path")" "$(bytes_to_human $size)"
            done < "$current_sizes_file"
        fi
        
        rm -f "$current_sizes_file" "$changes_file"
        return 0
    fi
    
    # Compare with previous sizes
    while IFS='|' read -r curr_size curr_path; do
        local prev_size=0
        local found=false
        
        # Find corresponding previous size
        while IFS='|' read -r p_size p_path; do
            if [[ "$p_path" == "$curr_path" ]]; then
                prev_size=$p_size
                found=true
                break
            fi
        done < "$previous_sizes_file"
        
        # Calculate difference
        local diff=$(calculate_diff $prev_size $curr_size)
        
        # Only include if change is above threshold
        if (( ${diff#-} >= THRESHOLD )); then
            echo "$curr_path|$prev_size|$curr_size|$diff" >> "$changes_file"
        fi
    done < "$current_sizes_file"
    
    # Display results if there are changes
    if [[ -s "$changes_file" ]]; then
        case "$OUTPUT_FORMAT" in
            "table")
                format_table "$current_time" "$changes_file"
                ;;
            "json")
                format_json "$current_time" "$changes_file"
                ;;
            "csv")
                format_csv "$current_time" "$changes_file"
                ;;
        esac
        
        if [[ "$SHOW_SUMMARY" == "true" ]]; then
            show_summary "$changes_file"
        fi
        
        echo "[$current_time] Changes detected and logged" >> "$LOG_FILE"
    else
        echo "[$current_time] No significant changes detected (threshold: $(bytes_to_human $THRESHOLD))" | tee -a "$LOG_FILE"
    fi
    
    # Update previous sizes
    cp "$current_sizes_file" "$previous_sizes_file"
    
    # Cleanup
    rm -f "$current_sizes_file" "$changes_file"
}

# Function to handle cleanup on exit
cleanup() {
    echo -e "\n${YELLOW}Monitoring stopped. Log file: $LOG_FILE${NC}"
    exit 0
}

# Set up signal handlers
trap cleanup SIGINT SIGTERM

# Main execution
echo -e "${CYAN}File Size Monitor Starting...${NC}"
echo "Target directory: $TARGET_DIR"
echo "Log file: $LOG_FILE"
echo "Monitoring interval: ${INTERVAL}s"
echo "Change threshold: $(bytes_to_human $THRESHOLD)"
echo "Output format: $OUTPUT_FORMAT"
echo "Continuous mode: $CONTINUOUS"

# Check if target directory exists and is accessible
if ! sudo test -d "$TARGET_DIR"; then
    echo -e "${RED}Error: Target directory $TARGET_DIR does not exist or is not accessible${NC}"
    exit 1
fi

# Check if we have necessary tools
for tool in du bc; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo -e "${RED}Error: Required tool '$tool' is not installed${NC}"
        exit 1
    fi
done

# Perform monitoring
if [[ "$CONTINUOUS" == "true" ]]; then
    echo -e "${GREEN}Starting continuous monitoring (Press Ctrl+C to stop)${NC}"
    while true; do
        perform_check
        sleep "$INTERVAL"
    done
else
    echo -e "${GREEN}Performing single check${NC}"
    perform_check
fi

echo -e "${CYAN}Monitoring completed. Log saved to: $LOG_FILE${NC}"
