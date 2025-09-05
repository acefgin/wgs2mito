#!/usr/bin/env bash
# Google Drive Upload Module
# Handles Google Drive upload functionality and file tracking

# Google Drive upload functions
setup_google_drive() {
    print_section "GOOGLE DRIVE CONFIGURATION"
    
    # Check if upload_to_gdrive.sh script is available
    if [[ ! -f "$GDRIVE_SCRIPT_PATH" ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} Google Drive upload script not found: $GDRIVE_SCRIPT_PATH"
        echo -e "${YELLOW}${INFO_SYMBOL}${NC} Please ensure upload_to_gdrive.sh is in the same directory as this script"
        return 1
    fi
    
    # Check if script is executable
    if [[ ! -x "$GDRIVE_SCRIPT_PATH" ]]; then
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Making upload script executable..."
        chmod +x "$GDRIVE_SCRIPT_PATH"
    fi
    
    # Check dependencies
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Checking Google Drive upload dependencies..."
    local missing_deps=()
    
    if ! command -v curl >/dev/null 2>&1; then
        missing_deps+=("curl")
    fi
    
    if ! command -v jq >/dev/null 2>&1; then
        missing_deps+=("jq")
    fi
    
    if [[ ${#missing_deps[@]} -gt 0 ]]; then
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Missing dependencies for Google Drive upload: ${missing_deps[*]}"
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Install with: sudo apt-get install ${missing_deps[*]}"
        echo ""
        echo "Would you like to proceed without Google Drive upload? (y/N)"
        read -r response
        case "$response" in
            [yY]|[yY][eE][sS])
                echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Continuing without Google Drive upload"
                return 1
                ;;
            *)
                echo -e "${RED}${ERROR_SYMBOL}${NC} Cannot continue without dependencies"
                exit 1
                ;;
        esac
    fi
    
    echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Google Drive upload script ready"
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Script path: $GDRIVE_SCRIPT_PATH"
    
    if [[ -n "$GDRIVE_PARENT_FOLDER" ]]; then
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Target folder ID: $GDRIVE_PARENT_FOLDER"
        if [[ "$GDRIVE_SHARED_DRIVE" == "true" ]]; then
            echo -e "${BLUE}${INFO_SYMBOL}${NC} Using Shared Drive mode"
        fi
    else
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Will upload to Google Drive root folder"
    fi
    
    return 0
}

upload_to_google_drive() {
    local source_dir="$1"
    
    print_section "GOOGLE DRIVE UPLOAD"
    
    # Check if source directory exists and has files
    if [[ ! -d "$source_dir" ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} Source directory not found: $source_dir"
        return 1
    fi
    
    # Find all uploadable files (FASTA, logs, TSV, etc.)
    local all_files=()
    local fasta_files=($(find "$source_dir" -name "*.fasta" -o -name "*.fa" -type f 2>/dev/null))
    local log_files=($(find "$source_dir" -name "*.log" -o -name "*.txt" -type f 2>/dev/null))
    local data_files=($(find "$source_dir" -name "*.tsv" -o -name "*.csv" -type f 2>/dev/null))
    local other_files=($(find "$source_dir" -name "*.bam" -o -name "*.vcf" -o -name "*.vcf.gz" -o -name "*.bcf" -o -name "*.bai" -o -name "*.tbi" -o -name "*.csi" -type f 2>/dev/null))
    
    # Combine all file arrays
    all_files=("${fasta_files[@]}" "${log_files[@]}" "${data_files[@]}" "${other_files[@]}")
    
    if [[ ${#all_files[@]} -eq 0 ]]; then
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} No uploadable files found in $source_dir"
        return 1
    fi
    
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Found ${BOLD}${#all_files[@]}${NC} files to upload"
    echo -e "${BLUE}${INFO_SYMBOL}${NC}   - FASTA files: ${#fasta_files[@]}"
    echo -e "${BLUE}${INFO_SYMBOL}${NC}   - Log/Text files: ${#log_files[@]}"
    echo -e "${BLUE}${INFO_SYMBOL}${NC}   - Data files (TSV/CSV): ${#data_files[@]}"
    echo -e "${BLUE}${INFO_SYMBOL}${NC}   - Other files (BAM/VCF): ${#other_files[@]}"
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Using upload script: $GDRIVE_SCRIPT_PATH"
    
    # Prepare command arguments
    local upload_cmd=("$GDRIVE_SCRIPT_PATH" "$source_dir")
    
    # Add parent folder if specified
    if [[ -n "$GDRIVE_PARENT_FOLDER" ]]; then
        upload_cmd+=("--parent" "$GDRIVE_PARENT_FOLDER")
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Target folder ID: $GDRIVE_PARENT_FOLDER"
    fi
    
    # Add shared drive flag if specified
    if [[ "$GDRIVE_SHARED_DRIVE" == "true" ]]; then
        upload_cmd+=("--shared-drive")
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Using Shared Drive mode"
    fi
    
    # Execute the upload script
    echo -e "${PROCESSING_SYMBOL} Starting Google Drive upload..."
    echo -e "${GRAY}Command: ${upload_cmd[*]}${NC}"
    echo ""
    
    if "${upload_cmd[@]}"; then
        echo -e "\n${GREEN}${SUCCESS_SYMBOL}${NC} Google Drive upload completed successfully!"
        return 0
    else
        local exit_code=$?
        echo -e "\n${RED}${ERROR_SYMBOL}${NC} Google Drive upload failed (exit code: $exit_code)"
        return $exit_code
    fi
}

# Function to ask user if they want to upload to Google Drive
ask_google_drive_upload() {
    echo ""
    echo "=================================================="
    echo "GOOGLE DRIVE UPLOAD OPTION"
    echo "=================================================="
    echo "Would you like to upload the generated files to Google Drive?"
    echo ""
    echo "This will:"
    echo "  - Upload all FASTA, log, TSV, and other result files using OAuth authentication"
    if [[ -n "$GDRIVE_PARENT_FOLDER" ]]; then
        echo "  - Upload directly to specified folder (ID: $GDRIVE_PARENT_FOLDER)"
        if [[ "$GDRIVE_SHARED_DRIVE" == "true" ]]; then
            echo "  - Use Shared Drive permissions"
        fi
    else
        echo "  - Upload to your Google Drive root folder"
    fi
    echo "  - Include an upload summary with processing details"
    echo "  - Verify successful upload"
    echo ""
    echo "Upload to Google Drive? (y/N)"
    read -r response
    case "$response" in
        [yY]|[yY][eE][sS])
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

# File tagging functions for upload tracking
create_upload_tag() {
    local file_path="$1"
    local upload_tag_dir="$OUTDIR/.upload_tags"
    mkdir -p "$upload_tag_dir"
    
    local file_basename=$(basename "$file_path")
    local tag_file="$upload_tag_dir/${file_basename}.uploaded"
    
    # Create tag file with upload metadata
    cat > "$tag_file" << EOF
UPLOADED_FILE=$file_path
UPLOAD_DATE=$(date '+%Y-%m-%d %H:%M:%S')
UPLOAD_COMMAND=./deployment/scripts/upload_to_gdrive.sh /mnt/data/results/mito_fasta/ --shared-drive --parent 1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5
FILE_SIZE=$(stat -c%s "$file_path" 2>/dev/null || echo "unknown")
FILE_MD5=$(md5sum "$file_path" 2>/dev/null | cut -d' ' -f1 || echo "unknown")
EOF
    
    echo "$tag_file"
}

check_upload_tag() {
    local file_path="$1"
    local upload_tag_dir="$OUTDIR/.upload_tags"
    local file_basename=$(basename "$file_path")
    local tag_file="$upload_tag_dir/${file_basename}.uploaded"
    
    [[ -f "$tag_file" ]]
}

get_unuploaded_files() {
    local source_dir="$1"
    local unuploaded_files=()
    
    while IFS= read -r -d '' file; do
        if ! check_upload_tag "$file"; then
            unuploaded_files+=("$file")
        fi
    done < <(find "$source_dir" \( -name "*.fasta" -o -name "*.fa" -o -name "*.log" -o -name "*.txt" -o -name "*.tsv" -o -name "*.csv" -o -name "*.bam" -o -name "*.vcf" -o -name "*.vcf.gz" -o -name "*.bcf" -o -name "*.bai" -o -name "*.tbi" -o -name "*.csi" \) -type f -print0 2>/dev/null)
    
    printf '%s\n' "${unuploaded_files[@]}"
}

# Main Google Drive upload handler
handle_google_drive_upload() {
    local successful_count="$1"
    
    if [[ "$ENABLE_GOOGLE_DRIVE" != "true" ]]; then
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Google Drive upload disabled in configuration."
        echo "Google Drive upload: DISABLED" >> "$SUCCESS_LOG"
        return 0
    fi
    
    if [[ $successful_count -eq 0 ]]; then
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} No successful processing results. Skipping Google Drive upload."
        return 0
    fi
    
    # Use the specified upload directory
    local upload_source_dir="/mnt/data/results/mito_fasta"
    if [[ ! -d "$upload_source_dir" ]]; then
        upload_source_dir="$OUTDIR/mito_fasta"
    fi
    
    # Check for files that haven't been uploaded yet
    local unuploaded_files=($(get_unuploaded_files "$upload_source_dir"))
    local total_file_count=$(find "$upload_source_dir" \( -name "*.fasta" -o -name "*.fa" -o -name "*.log" -o -name "*.txt" -o -name "*.tsv" -o -name "*.csv" -o -name "*.bam" -o -name "*.vcf" -o -name "*.vcf.gz" -o -name "*.bcf" -o -name "*.bai" -o -name "*.tbi" -o -name "*.csi" \) -type f 2>/dev/null | wc -l)
    local unuploaded_count=${#unuploaded_files[@]}
    
    if [[ $total_file_count -eq 0 ]]; then
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} No uploadable files found for Google Drive upload."
        return 1
    fi
    
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Found $total_file_count total files, $unuploaded_count not yet uploaded"
    
    if [[ $unuploaded_count -eq 0 ]]; then
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} All files already uploaded to Google Drive"
        echo "Google Drive upload: SKIPPED (all files already uploaded)" >> "$SUCCESS_LOG"
        return 0
    fi
    
    # Auto-upload mode or ask user
    local should_upload=false
    if [[ "$AUTO_UPLOAD_GDRIVE" == "true" ]]; then
        should_upload=true
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Auto-upload enabled, uploading to Google Drive..."
    else
        if ask_google_drive_upload; then
            should_upload=true
        fi
    fi
    
    if [[ "$should_upload" == false ]]; then
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Skipping Google Drive upload by user choice."
        return 0
    fi
    
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Uploading new files to Google Drive..."
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Upload source directory: $upload_source_dir"
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Target: Shared Drive folder ID 1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5"
    
    # Run the specific upload command
    local upload_cmd="./deployment/scripts/upload_to_gdrive.sh"
    local upload_args=("$upload_source_dir" "--shared-drive" "--parent" "1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5")
    
    echo -e "${PROCESSING_SYMBOL} Executing: $upload_cmd ${upload_args[*]}"
    
    if "$upload_cmd" "${upload_args[@]}"; then
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Google Drive upload completed successfully!"
        echo "Google Drive upload: SUCCESS - $unuploaded_count files uploaded" >> "$SUCCESS_LOG"
        
        # Tag all successfully uploaded files
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Tagging uploaded files to prevent re-upload..."
        local tagged_count=0
        for file in "${unuploaded_files[@]}"; do
            if [[ -f "$file" ]]; then
                local tag_file=$(create_upload_tag "$file")
                echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} Tagged: $(basename "$file")"
                ((tagged_count++))
            fi
        done
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Tagged $tagged_count files as uploaded"
        echo "Upload tags created: $tagged_count files" >> "$SUCCESS_LOG"
        
        return 0
    else
        local upload_exit_code=$?
        echo -e "${RED}${ERROR_SYMBOL}${NC} Google Drive upload failed (exit code: $upload_exit_code)"
        echo "Google Drive upload: FAILED (exit code: $upload_exit_code)" >> "$ERROR_LOG"
        return $upload_exit_code
    fi
}

# Export functions for use in other modules
export -f setup_google_drive
export -f upload_to_google_drive
export -f ask_google_drive_upload
export -f create_upload_tag
export -f check_upload_tag
export -f get_unuploaded_files
export -f handle_google_drive_upload
