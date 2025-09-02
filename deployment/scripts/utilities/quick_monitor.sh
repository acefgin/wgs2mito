#!/bin/bash

# Quick File Size Monitor Wrapper
# Provides easy access to common monitoring scenarios
# Author: Generated for rodent_mt_seq project

set -euo pipefail

# Get the directory where this script is located
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MONITOR_SCRIPT="$SCRIPT_DIR/monitor_file_sizes.sh"

# Colors
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
NC='\033[0m'

# Usage function
usage() {
    echo "Quick File Size Monitor - Common Use Cases"
    echo ""
    echo "Usage: $0 [COMMAND]"
    echo ""
    echo "Commands:"
    echo "  check         - Single size check with summary"
    echo "  watch         - Continuous monitoring every 30 seconds"
    echo "  watch-fast    - Continuous monitoring every 10 seconds"
    echo "  watch-slow    - Continuous monitoring every 2 minutes"
    echo "  json          - Single check with JSON output"
    echo "  csv           - Single check with CSV output"
    echo "  large-only    - Only show changes >= 10MB"
    echo "  help          - Show detailed help for main script"
    echo ""
    echo "Examples:"
    echo "  $0 check       # Quick size check"
    echo "  $0 watch       # Start continuous monitoring"
    echo "  $0 json        # Get JSON output for scripting"
}

case "${1:-usage}" in
    "check")
        echo -e "${GREEN}Performing quick size check with summary...${NC}"
        "$MONITOR_SCRIPT" -s
        ;;
    "watch")
        echo -e "${BLUE}Starting continuous monitoring (30s intervals)...${NC}"
        echo -e "${YELLOW}Press Ctrl+C to stop${NC}"
        "$MONITOR_SCRIPT" -c -i 30 -s
        ;;
    "watch-fast")
        echo -e "${BLUE}Starting fast continuous monitoring (10s intervals)...${NC}"
        echo -e "${YELLOW}Press Ctrl+C to stop${NC}"
        "$MONITOR_SCRIPT" -c -i 10 -s
        ;;
    "watch-slow")
        echo -e "${BLUE}Starting slow continuous monitoring (2min intervals)...${NC}"
        echo -e "${YELLOW}Press Ctrl+C to stop${NC}"
        "$MONITOR_SCRIPT" -c -i 120 -s
        ;;
    "json")
        echo -e "${GREEN}Generating JSON output...${NC}"
        "$MONITOR_SCRIPT" -o json -s
        ;;
    "csv")
        echo -e "${GREEN}Generating CSV output...${NC}"
        "$MONITOR_SCRIPT" -o csv
        ;;
    "large-only")
        echo -e "${GREEN}Showing only large changes (>=10MB)...${NC}"
        "$MONITOR_SCRIPT" -t 10485760 -s
        ;;
    "help")
        "$MONITOR_SCRIPT" --help
        ;;
    "usage"|*)
        usage
        ;;
esac
