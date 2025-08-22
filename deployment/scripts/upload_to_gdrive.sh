#!/usr/bin/env bash
# Standalone Google Drive Upload Script for Rodent Mitochondrial Sequences
# 
# This script uploads FASTA files from a previous seqGet_aws.sh run to Google Drive
# 
# Usage: ./upload_to_gdrive.sh [FASTA_DIRECTORY]
#   FASTA_DIRECTORY: Directory containing *_mito_sequences.fasta files (default: ./mito_fasta)

set -euo pipefail

# Configuration
DEFAULT_FASTA_DIR="./mito_fasta"
GDRIVE_REMOTE="rodent_mt_gdrive"

# Colors and symbols (simplified)
if [[ -t 1 ]] && command -v tput >/dev/null 2>&1; then
    RED='\033[0;31m'
    GREEN='\033[0;32m'
    YELLOW='\033[1;33m'
    BLUE='\033[0;34m'
    CYAN='\033[0;36m'
    GRAY='\033[0;90m'
    NC='\033[0m'
    BOLD='\033[1m'
    SUCCESS_SYMBOL='✓'
    ERROR_SYMBOL='✗'
    WARNING_SYMBOL='⚠'
    INFO_SYMBOL='ℹ'
    PROCESSING_SYMBOL='●'
else
    RED='' GREEN='' YELLOW='' BLUE='' CYAN='' GRAY='' NC='' BOLD=''
    SUCCESS_SYMBOL='[OK]' ERROR_SYMBOL='[ERR]' WARNING_SYMBOL='[WARN]' INFO_SYMBOL='[INFO]' PROCESSING_SYMBOL='[PROC]'
fi

print_header() {
    local title="$1"
    local width=60
    local border=$(printf "%-${width}s" "" | tr ' ' '=')
    
    echo -e "\n${CYAN}$border${NC}"
    echo -e "${CYAN}$title${NC}"
    echo -e "${CYAN}$border${NC}"
}

print_section() {
    local title="$1"
    local width=50
    local border=$(printf "%-${width}s" "" | tr ' ' '-')
    
    echo -e "\n${CYAN}$border${NC}"
    echo -e "${CYAN}$title${NC}"
    echo -e "${CYAN}$border${NC}"
}

setup_rclone() {
    if ! command -v rclone >/dev/null 2>&1; then
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} rclone not found. Installing rclone..."
        
        if command -v curl >/dev/null 2>&1; then
            curl https://rclone.org/install.sh | sudo bash
        elif command -v wget >/dev/null 2>&1; then
            wget -qO- https://rclone.org/install.sh | sudo bash
        else
            echo -e "${RED}${ERROR_SYMBOL}${NC} Cannot install rclone: neither curl nor wget available"
            echo -e "${YELLOW}${INFO_SYMBOL}${NC} Please install rclone manually: https://rclone.org/install/"
            exit 1
        fi
        
        if ! command -v rclone >/dev/null 2>&1; then
            echo -e "${RED}${ERROR_SYMBOL}${NC} rclone installation failed"
            exit 1
        fi
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} rclone installed successfully"
    else
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} rclone is available"
    fi
}

configure_google_drive() {
    if rclone listremotes | grep -q "^${GDRIVE_REMOTE}:"; then
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Google Drive remote '${GDRIVE_REMOTE}' already configured"
        return 0
    fi
    
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Google Drive remote not configured"
    echo ""
    echo "============================================================"
    echo "GOOGLE DRIVE CONFIGURATION REQUIRED"
    echo "============================================================"
    echo "Please configure rclone for Google Drive access:"
    echo ""
    echo "1. Run: rclone config"
    echo "2. Choose 'n' for new remote"
    echo "3. Name: ${GDRIVE_REMOTE}"
    echo "4. Choose 'drive' for Google Drive"
    echo "5. Leave client_id and client_secret blank (press Enter)"
    echo "6. Choose 'drive' scope (full access for upload)"
    echo "7. Leave root_folder_id blank"
    echo "8. Choose 'y' for advanced config"
    echo "9. Choose 'y' to auto config (opens browser)"
    echo "10. Authenticate in browser"
    echo "11. Choose 'y' to confirm"
    echo "12. Choose 'q' to quit"
    echo "============================================================"
    
    rclone config
    
    if rclone listremotes | grep -q "^${GDRIVE_REMOTE}:"; then
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Configuration successful!"
        return 0
    else
        echo -e "${RED}${ERROR_SYMBOL}${NC} Configuration failed. Remote '${GDRIVE_REMOTE}' not found."
        exit 1
    fi
}

upload_fasta_files() {
    local source_dir="$1"
    
    if [[ ! -d "$source_dir" ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} Directory not found: $source_dir"
        exit 1
    fi
    
    local fasta_files=($(find "$source_dir" -name "*_mito_sequences.fasta" -type f 2>/dev/null))
    if [[ ${#fasta_files[@]} -eq 0 ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} No FASTA files (*_mito_sequences.fasta) found in $source_dir"
        exit 1
    fi
    
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Found ${BOLD}${#fasta_files[@]}${NC} FASTA files to upload"
    
    # Test connection
    echo -e "${PROCESSING_SYMBOL} Testing Google Drive connection..."
    if ! rclone lsd "${GDRIVE_REMOTE}:" --max-depth 1 >/dev/null 2>&1; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} Cannot connect to Google Drive"
        echo "Try: rclone config reconnect ${GDRIVE_REMOTE}:"
        exit 1
    fi
    echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Connection successful"
    
    # Create timestamped folder
    local timestamp=$(date '+%Y%m%d_%H%M%S')
    local folder_name="rodent_mt_sequences_${timestamp}"
    local target_path="${GDRIVE_REMOTE}:${folder_name}"
    
    echo -e "${PROCESSING_SYMBOL} Creating folder: ${CYAN}${folder_name}${NC}"
    rclone mkdir "$target_path" 2>/dev/null || true
    
    # Create summary
    local summary_file="/tmp/upload_summary_${timestamp}.txt"
    cat > "$summary_file" <<EOF
Rodent Mitochondrial Sequences Upload
====================================
Upload Date: $(date)
Source Directory: $(realpath "$source_dir")
Total Files: ${#fasta_files[@]}

File List:
EOF
    
    for fasta_file in "${fasta_files[@]}"; do
        local filename=$(basename "$fasta_file")
        local filesize=$(ls -lh "$fasta_file" | awk '{print $5}')
        local seq_count=$(grep -c "^>" "$fasta_file" 2>/dev/null || echo "0")
        echo "  - ${filename} (${filesize}, ${seq_count} sequences)" >> "$summary_file"
    done
    
    # Upload summary
    echo -e "${PROCESSING_SYMBOL} Uploading summary..."
    rclone copy "$summary_file" "$target_path/"
    
    # Upload FASTA files
    local success=0
    local failed=0
    
    echo -e "${PROCESSING_SYMBOL} Uploading FASTA files..."
    for fasta_file in "${fasta_files[@]}"; do
        local filename=$(basename "$fasta_file")
        local filesize=$(ls -lh "$fasta_file" | awk '{print $5}')
        
        echo -e "  ${PROCESSING_SYMBOL} ${filename} (${filesize})"
        
        if rclone copy "$fasta_file" "$target_path/" --progress --retries 3; then
            echo -e "    ${GREEN}${SUCCESS_SYMBOL}${NC} Success"
            ((success++))
        else
            echo -e "    ${RED}${ERROR_SYMBOL}${NC} Failed"
            ((failed++))
        fi
    done
    
    # Results
    echo -e "\n${CYAN}=== UPLOAD COMPLETE ===${NC}"
    echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Successful: ${BOLD}${success}${NC} files"
    [[ $failed -gt 0 ]] && echo -e "${RED}${ERROR_SYMBOL}${NC} Failed: ${BOLD}${failed}${NC} files"
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Google Drive folder: ${BOLD}${folder_name}${NC}"
    
    # Verify
    echo -e "\n${PROCESSING_SYMBOL} Verifying upload..."
    local remote_count=$(rclone ls "$target_path/" 2>/dev/null | wc -l)
    echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Found ${BOLD}${remote_count}${NC} files in Google Drive"
    
    # Cleanup
    rm -f "$summary_file"
    
    if [[ $failed -eq 0 ]]; then
        echo -e "\n${GREEN}${SUCCESS_SYMBOL}${NC} All files uploaded successfully!"
        exit 0
    else
        echo -e "\n${YELLOW}${WARNING_SYMBOL}${NC} Some files failed to upload"
        exit 1
    fi
}

# Main execution
main() {
    local fasta_dir="${1:-$DEFAULT_FASTA_DIR}"
    
    print_header "GOOGLE DRIVE UPLOAD FOR RODENT MT SEQUENCES"
    
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Source directory: ${BOLD}$(realpath "$fasta_dir" 2>/dev/null || echo "$fasta_dir")${NC}"
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Target: Google Drive folder (timestamped)"
    
    print_section "SETUP"
    setup_rclone
    configure_google_drive
    
    print_section "UPLOAD"
    upload_fasta_files "$fasta_dir"
}

# Help message
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    cat << EOF
Standalone Google Drive Upload Script

Usage: $0 [FASTA_DIRECTORY]

Arguments:
  FASTA_DIRECTORY    Directory containing *_mito_sequences.fasta files
                     Default: ./mito_fasta

This script:
  1. Installs rclone if needed
  2. Configures Google Drive access (first time only)
  3. Creates a timestamped folder in Google Drive
  4. Uploads all *_mito_sequences.fasta files
  5. Creates an upload summary
  6. Verifies successful upload

Examples:
  $0                           # Upload from ./mito_fasta
  $0 /path/to/results/mito_fasta    # Upload from custom directory

EOF
    exit 0
fi

# Run main function
main "$@"
