#!/usr/bin/env bash
# FASTA File Cleanup Maintenance Script
# 
# This script safely removes FASTA files that have been successfully uploaded to Google Drive
# and manages the upload tracking tags to maintain system cleanliness.
#
# Features:
# - Verifies files are properly tagged as uploaded before deletion
# - Interactive and batch modes
# - Dry-run capability for safety
# - Comprehensive logging and reporting
# - Age-based cleanup options
# - Storage space recovery reporting

set -euo pipefail

# Script configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_RESULTS_DIR="/mnt/data/results"
DEFAULT_PIPELINE_DIR="/pipeline/results"

# Color and formatting setup
setup_colors() {
    if [[ "${NO_COLOR:-}" == "1" ]] || [[ "${TERM:-}" == "dumb" ]] || ! [[ -t 1 ]]; then
        # No colors
        RED='' GREEN='' YELLOW='' BLUE='' PURPLE='' CYAN='' WHITE='' GRAY='' NC=''
        BOLD='' DIM='' UNDERLINE=''
        SUCCESS_SYMBOL='[OK]' ERROR_SYMBOL='[ERR]' WARNING_SYMBOL='[WARN]' INFO_SYMBOL='[INFO]'
    else
        # Colors enabled
        RED='\033[0;31m' GREEN='\033[0;32m' YELLOW='\033[1;33m' BLUE='\033[0;34m'
        PURPLE='\033[0;35m' CYAN='\033[0;36m' WHITE='\033[1;37m' GRAY='\033[0;90m' NC='\033[0m'
        BOLD='\033[1m' DIM='\033[2m' UNDERLINE='\033[4m'
        SUCCESS_SYMBOL='✓' ERROR_SYMBOL='✗' WARNING_SYMBOL='⚠' INFO_SYMBOL='ℹ'
    fi
}

setup_colors

# Logging functions
log_info() { echo -e "${BLUE}${INFO_SYMBOL}${NC} $1"; }
log_success() { echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} $1"; }
log_warning() { echo -e "${YELLOW}${WARNING_SYMBOL}${NC} $1"; }
log_error() { echo -e "${RED}${ERROR_SYMBOL}${NC} $1"; }

# Help function
show_help() {
    cat << EOF
${BOLD}FASTA File Cleanup Maintenance Script${NC}

This script helps clean up FASTA files that have been successfully uploaded to Google Drive.

${BOLD}USAGE:${NC}
    $0 [OPTIONS] [DIRECTORY]

${BOLD}OPTIONS:${NC}
    -h, --help              Show this help message
    -n, --dry-run           Show what would be deleted without actually deleting
    -f, --force             Skip interactive confirmations (batch mode)
    -a, --age DAYS          Only clean files older than DAYS (default: 7)
    -k, --keep-tags         Keep upload tag files after cleaning FASTA files
    -r, --report-only       Generate cleanup report without performing any deletions
    -v, --verbose           Enable verbose output

${BOLD}ARGUMENTS:${NC}
    DIRECTORY              Directory containing FASTA files to clean (auto-detected if not provided)

${BOLD}EXAMPLES:${NC}
    # Interactive cleanup with 7-day age limit
    $0

    # Dry run to see what would be cleaned
    $0 --dry-run /mnt/data/results/mito_fasta

    # Batch cleanup of files older than 30 days
    $0 --force --age 30

    # Generate report only
    $0 --report-only

${BOLD}SAFETY FEATURES:${NC}
    - Only deletes files with valid upload tags
    - Verifies upload success before deletion
    - Age-based filtering to prevent accidental deletion of recent files
    - Dry-run mode for safe previewing
    - Comprehensive logging and reporting

EOF
}

# Parse command line arguments
DRY_RUN=false
FORCE=false
AGE_DAYS=7
KEEP_TAGS=false
REPORT_ONLY=false
VERBOSE=false
TARGET_DIR=""

while [[ $# -gt 0 ]]; do
    case $1 in
        -h|--help)
            show_help
            exit 0
            ;;
        -n|--dry-run)
            DRY_RUN=true
            shift
            ;;
        -f|--force)
            FORCE=true
            shift
            ;;
        -a|--age)
            AGE_DAYS="$2"
            if ! [[ "$AGE_DAYS" =~ ^[0-9]+$ ]]; then
                log_error "Age must be a positive integer"
                exit 1
            fi
            shift 2
            ;;
        -k|--keep-tags)
            KEEP_TAGS=true
            shift
            ;;
        -r|--report-only)
            REPORT_ONLY=true
            shift
            ;;
        -v|--verbose)
            VERBOSE=true
            shift
            ;;
        -*)
            log_error "Unknown option: $1"
            show_help
            exit 1
            ;;
        *)
            if [[ -z "$TARGET_DIR" ]]; then
                TARGET_DIR="$1"
            else
                log_error "Multiple directories specified. Please provide only one."
                exit 1
            fi
            shift
            ;;
    esac
done

# Auto-detect target directory if not provided
if [[ -z "$TARGET_DIR" ]]; then
    if [[ -d "$DEFAULT_RESULTS_DIR/mito_fasta" ]]; then
        TARGET_DIR="$DEFAULT_RESULTS_DIR/mito_fasta"
    elif [[ -d "$DEFAULT_PIPELINE_DIR/mito_fasta" ]]; then
        TARGET_DIR="$DEFAULT_PIPELINE_DIR/mito_fasta"
    else
        log_error "Cannot auto-detect FASTA directory. Please specify one."
        echo "Expected locations:"
        echo "  - $DEFAULT_RESULTS_DIR/mito_fasta"
        echo "  - $DEFAULT_PIPELINE_DIR/mito_fasta"
        exit 1
    fi
fi

# Validate target directory
if [[ ! -d "$TARGET_DIR" ]]; then
    log_error "Directory not found: $TARGET_DIR"
    exit 1
fi

# Determine upload tags directory
RESULTS_DIR=$(dirname "$TARGET_DIR")
UPLOAD_TAGS_DIR="$RESULTS_DIR/.upload_tags"

if [[ ! -d "$UPLOAD_TAGS_DIR" ]]; then
    log_warning "Upload tags directory not found: $UPLOAD_TAGS_DIR"
    log_info "This suggests no files have been uploaded yet, or the directory structure is different."
    exit 0
fi

# Print configuration
echo -e "${BOLD}FASTA Cleanup Configuration:${NC}"
echo -e "  Target directory: ${CYAN}$TARGET_DIR${NC}"
echo -e "  Upload tags directory: ${CYAN}$UPLOAD_TAGS_DIR${NC}"
echo -e "  Age threshold: ${YELLOW}$AGE_DAYS days${NC}"
echo -e "  Mode: ${BOLD}$(if [[ "$DRY_RUN" == true ]]; then echo "DRY RUN"; elif [[ "$REPORT_ONLY" == true ]]; then echo "REPORT ONLY"; else echo "CLEANUP"; fi)${NC}"
if [[ "$FORCE" == true ]]; then
    echo -e "  Interaction: ${YELLOW}BATCH (no prompts)${NC}"
fi
echo ""

# Function to check if file has valid upload tag
has_valid_upload_tag() {
    local fasta_file="$1"
    local basename=$(basename "$fasta_file")
    local tag_file="$UPLOAD_TAGS_DIR/${basename}.uploaded"
    
    if [[ ! -f "$tag_file" ]]; then
        return 1
    fi
    
    # Verify tag file contains expected metadata
    if ! grep -q "^UPLOADED_FILE=" "$tag_file" || ! grep -q "^UPLOAD_DATE=" "$tag_file"; then
        log_warning "Invalid tag file format: $tag_file"
        return 1
    fi
    
    return 0
}

# Function to get file age in days
get_file_age_days() {
    local file="$1"
    local file_mtime=$(stat -c %Y "$file" 2>/dev/null || echo "0")
    local current_time=$(date +%s)
    local age_seconds=$((current_time - file_mtime))
    local age_days=$((age_seconds / 86400))
    echo "$age_days"
}

# Function to get human-readable file size
get_human_size() {
    local file="$1"
    if [[ -f "$file" ]]; then
        local size=$(stat -c%s "$file" 2>/dev/null || echo "0")
        if command -v numfmt >/dev/null 2>&1; then
            numfmt --to=iec-i --suffix=B "$size"
        else
            # Fallback for systems without numfmt
            ls -lh "$file" 2>/dev/null | awk '{print $5}' || echo "unknown"
        fi
    else
        echo "0B"
    fi
}

# Scan for cleanable files
log_info "Scanning for FASTA files eligible for cleanup..."

declare -a CLEANABLE_FILES=()
declare -a SIZES=()
declare -a AGES=()
TOTAL_SIZE=0
TOTAL_FILES=0

while IFS= read -r -d '' fasta_file; do
    ((TOTAL_FILES++))
    
    if [[ "$VERBOSE" == true ]]; then
        log_info "Checking: $(basename "$fasta_file")"
    fi
    
    # Check if file has upload tag
    if ! has_valid_upload_tag "$fasta_file"; then
        if [[ "$VERBOSE" == true ]]; then
            log_warning "  No upload tag - skipping"
        fi
        continue
    fi
    
    # Check file age
    local file_age=$(get_file_age_days "$fasta_file")
    if [[ $file_age -lt $AGE_DAYS ]]; then
        if [[ "$VERBOSE" == true ]]; then
            log_info "  Too recent ($file_age days) - skipping"
        fi
        continue
    fi
    
    # File is eligible for cleanup
    CLEANABLE_FILES+=("$fasta_file")
    local file_size=$(stat -c%s "$fasta_file" 2>/dev/null || echo "0")
    SIZES+=("$file_size")
    AGES+=("$file_age")
    TOTAL_SIZE=$((TOTAL_SIZE + file_size))
    
    if [[ "$VERBOSE" == true ]]; then
        log_success "  Eligible for cleanup (age: $file_age days, size: $(get_human_size "$fasta_file"))"
    fi
    
done < <(find "$TARGET_DIR" -name "*_mito_sequences.fasta" -type f -print0 2>/dev/null)

# Convert total size to human readable
TOTAL_SIZE_HUMAN=$(numfmt --to=iec-i --suffix=B "$TOTAL_SIZE" 2>/dev/null || echo "${TOTAL_SIZE}B")

# Generate report
echo -e "${BOLD}Cleanup Report:${NC}"
echo -e "  Total FASTA files found: ${BLUE}$TOTAL_FILES${NC}"
echo -e "  Files eligible for cleanup: ${YELLOW}${#CLEANABLE_FILES[@]}${NC}"
echo -e "  Total space to recover: ${GREEN}$TOTAL_SIZE_HUMAN${NC}"
echo ""

if [[ ${#CLEANABLE_FILES[@]} -eq 0 ]]; then
    log_info "No files eligible for cleanup."
    exit 0
fi

# Show detailed file list if verbose or in report mode
if [[ "$VERBOSE" == true ]] || [[ "$REPORT_ONLY" == true ]]; then
    echo -e "${BOLD}Files eligible for cleanup:${NC}"
    for i in "${!CLEANABLE_FILES[@]}"; do
        local file="${CLEANABLE_FILES[$i]}"
        local size_human=$(numfmt --to=iec-i --suffix=B "${SIZES[$i]}" 2>/dev/null || echo "${SIZES[$i]}B")
        local age="${AGES[$i]}"
        echo -e "  ${GRAY}$((i+1)).${NC} $(basename "$file") ${CYAN}($size_human, ${age}d old)${NC}"
    done
    echo ""
fi

# Exit if report-only mode
if [[ "$REPORT_ONLY" == true ]]; then
    log_info "Report completed. No files were deleted."
    exit 0
fi

# Confirm deletion unless forced
if [[ "$FORCE" != true ]] && [[ "$DRY_RUN" != true ]]; then
    echo -e "${YELLOW}Warning: This will permanently delete ${#CLEANABLE_FILES[@]} FASTA files (${TOTAL_SIZE_HUMAN}).${NC}"
    echo "These files have been uploaded to Google Drive and tagged as uploaded."
    echo ""
    echo "Continue with cleanup? (y/N)"
    read -r response
    case "$response" in
        [yY]|[yY][eE][sS])
            log_info "Proceeding with cleanup..."
            ;;
        *)
            log_info "Cleanup cancelled by user."
            exit 0
            ;;
    esac
fi

# Perform cleanup
if [[ "$DRY_RUN" == true ]]; then
    log_info "DRY RUN: The following actions would be performed:"
fi

DELETED_COUNT=0
DELETED_SIZE=0
FAILED_COUNT=0

for i in "${!CLEANABLE_FILES[@]}"; do
    local file="${CLEANABLE_FILES[$i]}"
    local basename=$(basename "$file")
    local tag_file="$UPLOAD_TAGS_DIR/${basename}.uploaded"
    local file_size="${SIZES[$i]}"
    
    if [[ "$DRY_RUN" == true ]]; then
        echo -e "  ${YELLOW}Would delete:${NC} $basename ($(get_human_size "$file"))"
        if [[ "$KEEP_TAGS" != true ]]; then
            echo -e "  ${YELLOW}Would delete tag:${NC} $(basename "$tag_file")"
        fi
    else
        # Actually delete the file
        if rm -f "$file" 2>/dev/null; then
            log_success "Deleted: $basename ($(get_human_size "$file"))"
            ((DELETED_COUNT++))
            DELETED_SIZE=$((DELETED_SIZE + file_size))
            
            # Delete tag file unless keeping tags
            if [[ "$KEEP_TAGS" != true ]]; then
                if rm -f "$tag_file" 2>/dev/null; then
                    if [[ "$VERBOSE" == true ]]; then
                        echo -e "  ${GRAY}Removed tag: $(basename "$tag_file")${NC}"
                    fi
                else
                    log_warning "  Failed to remove tag file: $tag_file"
                fi
            fi
        else
            log_error "Failed to delete: $basename"
            ((FAILED_COUNT++))
        fi
    fi
done

# Final summary
echo ""
if [[ "$DRY_RUN" == true ]]; then
    echo -e "${BOLD}Dry Run Summary:${NC}"
    echo -e "  Files that would be deleted: ${YELLOW}${#CLEANABLE_FILES[@]}${NC}"
    echo -e "  Space that would be recovered: ${GREEN}$TOTAL_SIZE_HUMAN${NC}"
    echo -e "  Tag files that would be removed: ${YELLOW}$(if [[ "$KEEP_TAGS" == true ]]; then echo "0 (keeping tags)"; else echo "${#CLEANABLE_FILES[@]}"; fi)${NC}"
else
    echo -e "${BOLD}Cleanup Summary:${NC}"
    echo -e "  Files successfully deleted: ${GREEN}$DELETED_COUNT${NC}"
    echo -e "  Files failed to delete: ${RED}$FAILED_COUNT${NC}"
    
    if [[ $DELETED_SIZE -gt 0 ]]; then
        local deleted_size_human=$(numfmt --to=iec-i --suffix=B "$DELETED_SIZE" 2>/dev/null || echo "${DELETED_SIZE}B")
        echo -e "  Space recovered: ${GREEN}$deleted_size_human${NC}"
    fi
    
    if [[ "$KEEP_TAGS" == true ]]; then
        echo -e "  Upload tags: ${BLUE}Preserved${NC}"
    else
        echo -e "  Upload tags: ${YELLOW}Removed${NC}"
    fi
    
    if [[ $DELETED_COUNT -gt 0 ]]; then
        log_success "Cleanup completed successfully!"
    else
        log_warning "No files were cleaned up."
    fi
fi

# Show remaining storage info
if [[ "$DRY_RUN" != true ]] && [[ $DELETED_COUNT -gt 0 ]]; then
    echo ""
    log_info "Updated storage usage:"
    if command -v df >/dev/null 2>&1; then
        local usage=$(df -h "$TARGET_DIR" 2>/dev/null | tail -1 | awk '{print "Used: " $3 ", Available: " $4 ", " $5 " full"}')
        echo -e "  ${CYAN}$TARGET_DIR${NC}: $usage"
    fi
fi

exit 0

