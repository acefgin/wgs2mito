#!/usr/bin/env bash
# Adaptive Mitochondrial Sequence Extraction Pipeline (Modular Version)
# 
# This script intelligently chooses the best approach for extracting mitochondrial sequences:
# 1. If SRA alignments are available: Use sam-dump --aligned-region (preserves original alignments)
# 2. If no SRA alignments: Use streaming fasterq-dump to extract sequences as FASTA
#
# Features:
# - AWS S3 optimization for better connectivity: https://registry.opendata.aws/ncbi-sra/
# - Automatic fallback mechanism between approaches
# - DEFAULT: Alignment-based mode for high accuracy mitochondrial sequence extraction
# - FALLBACK: Alignment-free mode when aligners are unavailable
# - Creates BAM files for pipeline compatibility (no VCF files generated)
# - Consistent output naming: {SRR}_mito_sequences.fasta
# - Comprehensive error handling and progress monitoring
# - Streaming data processing to minimize local storage requirements
# - Modular architecture for maintainability

# Remove strict error handling for the main script - we'll handle errors manually
set -uo pipefail

# ============================================================================
# MODULE LOADING SECTION
# ============================================================================

# Get the directory where this script is located
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODULES_DIR="$SCRIPT_DIR/modules"

# Function to safely source a module
source_module() {
    local module_name="$1"
    local module_path="$MODULES_DIR/${module_name}.sh"
    
    if [[ -f "$module_path" ]]; then
        echo "Loading module: $module_name"
        source "$module_path"
        echo "✓ Module loaded: $module_name"
    else
        echo "✗ ERROR: Module not found: $module_path"
        echo "Please ensure all required modules are in the modules directory."
        exit 1
    fi
}

# Load all required modules in dependency order
echo "=================================================="
echo "LOADING PIPELINE MODULES"
echo "=================================================="

source_module "config_setup"       # Configuration and environment setup
source_module "logging_utils"      # Logging and monitoring utilities  
source_module "tools_check"        # Tool availability and setup
source_module "sra_config"         # SRA configuration and cache management
source_module "srr_processing"     # Main SRR processing functions
source_module "parallel_processing" # Parallel processing and monitoring
source_module "gdrive_upload"      # Google Drive upload functionality

echo ""
echo "✓ All modules loaded successfully"
echo ""

# ============================================================================
# MAIN PIPELINE EXECUTION
# ============================================================================

# Initialize all configuration and environment
print_header "INITIALIZING PIPELINE ENVIRONMENT"
initialize_configuration

# Initialize logging
initialize_logs

# Check tool availability 
initialize_tools

# Setup SRA configuration
initialize_sra

# Export all required variables for parallel processing
export_parallel_environment() {
    # Core configuration
    export OUTDIR REF ERROR_LOG SUCCESS_LOG TMPDIR TMP TEMP MOUNT
    export USE_COLORS PROGRESS_UPDATE_INTERVAL USE_UNICODE
    export FASTERQ_TEMP_DIR FASTERQ_OUTPUT_DIR
    export ENABLE_GOOGLE_DRIVE AUTO_UPLOAD_GDRIVE
    export ENABLE_ALIGNMENT_MODE ALIGNMENT_MODE SUBSPECIES_REF PREFERRED_ALIGNER
    export ENABLE_SUBSPECIES_DETECTION THREADS

    # Color variables
    export RED GREEN YELLOW BLUE PURPLE CYAN WHITE GRAY NC
    export BRIGHT_RED BRIGHT_GREEN BRIGHT_YELLOW BRIGHT_BLUE BRIGHT_PURPLE BRIGHT_CYAN
    export BG_RED BG_GREEN BG_YELLOW BG_BLUE BOLD DIM UNDERLINE BLINK REVERSE CLEAR_LINE

    # Symbol variables
    export SUCCESS_SYMBOL ERROR_SYMBOL WARNING_SYMBOL INFO_SYMBOL PROCESSING_SYMBOL
    export ARROW_SYMBOL CHECK_SYMBOL CROSS_SYMBOL PROGRESS_SYMBOL GEAR_SYMBOL

    # Tool-specific temp directories
    export SAMTOOLS_TEMP_DIR BCFTOOLS_TEMP_DIR JAVA_TMP_DIR _JAVA_OPTIONS
    export GZIP_TMPDIR SORT_TMPDIR

    # SRA environment variables
    export SRA_CACHEDIR NCBI_HOME VDB_ROOT NCBI_SETTINGS SRA_CACHE_DIR
    export SRA_NO_AUTO_DOWNLOAD NCBI_VDB_QUALITY
}

export_parallel_environment

# Export all module functions for parallel processing
export_module_functions() {
    # From srr_processing.sh
    export -f extract_mito_with_sam_dump
    export -f extract_mito_with_minimap2_streaming
    export -f extract_mito_adaptive_streaming
    export -f extract_mito_original_fastq
    export -f extract_mito_with_fastq
    export -f process_bam_to_consensus
    export -f process_aligned_srr
    export -f process_nonaligned_srr
    
    # From config_setup.sh
    export -f select_subspecies_reference
    export -f get_mt_region_name
    
    # From sra_config.sh
    export -f check_sra_alignments
    export -f cleanup_failed_srr
    export -f cleanup_header_cache
    
    # From tools_check.sh
    export -f safe_execute
    
    # From logging_utils.sh
    export -f log_error
    export -f log_success
    export -f log_info
    export -f log_warning
    export -f monitor_progress
    export -f atomic_increment
    export -f atomic_append
    export -f update_job_status
    export -f _get_file_size
    export -f _get_human_size
    export -f _update_parallel_status
    export -f _finalize_monitoring
    
    # From parallel_processing.sh
    export -f process_srr_parallel
    export -f show_parallel_progress
    
    # From gdrive_upload.sh
    export -f setup_google_drive
    export -f upload_to_google_drive
    export -f ask_google_drive_upload
    export -f handle_google_drive_upload
}

export_module_functions

# Initialize global counters
declare -i TOTAL_PROCESSED=0
declare -i SUCCESSFUL=0
declare -i FAILED=0
declare -a FAILED_SRRS=()
declare -a SUCCESSFUL_SRRS=()
declare -a ALIGNED_SRRS=()
declare -a NONALIGNED_SRRS=()

# ============================================================================
# MAIN PROCESSING PHASES
# ============================================================================

# PHASE 1: Scan all SRRs and separate them into aligned/non-aligned lists
print_header "PHASE 1: SCANNING SRRs FOR ALIGNMENT DATA"

declare -i TOTAL_SRRS=0

while read -r SRR; do
  # Skip empty lines and comments
  [[ -z "$SRR" || "$SRR" =~ ^#.*$ ]] && continue
  
  ((TOTAL_SRRS++))
  echo -e "\n${BOLD}Checking Run $SRR${NC} ${GRAY}($TOTAL_SRRS)${NC} for alignment data..."
  
  if check_sra_alignments "$SRR"; then
    echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} Has alignment data ${ARROW_SYMBOL} will use ${CYAN}sam-dump${NC} approach"
    ALIGNED_SRRS+=("$SRR")
  else
    echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} No alignment data ${ARROW_SYMBOL} will require ${CYAN}fasterq-dump${NC} approach"
    NONALIGNED_SRRS+=("$SRR")
  fi
done < "${1:-$DEFAULT_ACCESSION_LIST}"

print_section "SCAN RESULTS"
echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Scan complete!"
echo -e "  ${BOLD}Total SRRs:${NC} ${BRIGHT_BLUE}$TOTAL_SRRS${NC}"
echo -e "  ${BOLD}With alignment data:${NC} ${GREEN}${#ALIGNED_SRRS[@]}${NC} ${GRAY}(sam-dump approach)${NC}"
echo -e "  ${BOLD}Without alignment data:${NC} ${YELLOW}${#NONALIGNED_SRRS[@]}${NC} ${GRAY}(fasterq-dump approach)${NC}"
echo ""

# Save non-aligned SRRs to a file
if [[ ${#NONALIGNED_SRRS[@]} -gt 0 ]]; then
    printf "%s\n" "${NONALIGNED_SRRS[@]}" > "$OUTDIR/nonaligned_srrs.txt"
    echo "Non-aligned SRRs list saved to: $OUTDIR/nonaligned_srrs.txt"
fi

# PHASE 2: Process aligned SRRs first
if [[ ${#ALIGNED_SRRS[@]} -gt 0 ]]; then
    print_header "PHASE 2: ALIGNMENT PIPELINE - PROCESSING SRRs WITH EXISTING ALIGNMENT DATA"
    echo -e "Processing ${BRIGHT_BLUE}${#ALIGNED_SRRS[@]}${NC} SRRs with alignment data using alignment pipeline..."
    echo -e "${BLUE}${INFO_SYMBOL}${NC} ${BLUE}Using optimized sam-dump + subspecies realignment for maximum accuracy${NC}"
    echo ""
    
    # Process aligned SRRs using the batch processing function
    process_srr_batch "aligned" "ALIGNED_SRRS"
    
    print_section "ALIGNED SRRs PROCESSING COMPLETE"
    echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Processed ${BRIGHT_BLUE}${#ALIGNED_SRRS[@]}${NC} SRRs with alignment data"
    echo -e "  ${GREEN}Successful:${NC} ${BRIGHT_GREEN}$SUCCESSFUL${NC}"
    echo -e "  ${RED}Failed:${NC} ${BRIGHT_RED}$FAILED${NC}"
    echo ""
fi

# PHASE 3: Ask permission and process non-aligned SRRs
if [[ ${#NONALIGNED_SRRS[@]} -gt 0 ]]; then
    if ask_user_permission "${#NONALIGNED_SRRS[@]}"; then
        print_header "PHASE 3: ALIGNMENT PIPELINE - PROCESSING NON-ALIGNED SRRs"
        echo -e "Processing ${BRIGHT_BLUE}${#NONALIGNED_SRRS[@]}${NC} SRRs without alignment data using alignment pipeline..."
        echo -e "${BLUE}${INFO_SYMBOL}${NC} ${BLUE}Using streaming fasterq-dump + real-time alignment for optimal accuracy${NC}"
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Streaming alignment may take longer but provides higher quality results."
        echo ""
        
        # Process non-aligned SRRs using the batch processing function
        process_srr_batch "nonaligned" "NONALIGNED_SRRS"
    else
        echo ""
        echo "User chose not to process non-aligned SRRs."
        echo "You can process them later by running this script again"
        echo "using the saved list: $OUTDIR/nonaligned_srrs.txt"
        echo ""
    fi
fi

# ============================================================================
# FINAL REPORTING AND CLEANUP
# ============================================================================

# Generate final summary report
print_header "BATCH PROCESSING COMPLETE"
echo -e "${BOLD}Total SRR entries processed:${NC} ${BRIGHT_BLUE}$TOTAL_PROCESSED${NC}"
echo -e "${BOLD}Successfully completed:${NC} ${BRIGHT_GREEN}$SUCCESSFUL${NC}"
echo -e "${BOLD}Failed:${NC} ${BRIGHT_RED}$FAILED${NC}"
echo ""

if [[ ${#SUCCESSFUL_SRRS[@]} -gt 0 ]]; then
    echo -e "${GREEN}${SUCCESS_SYMBOL} Successfully processed SRRs:${NC}"
    local i=1
    for srr in "${SUCCESSFUL_SRRS[@]}"; do
        echo -e "  ${GRAY}${i}.${NC} ${GREEN}$srr${NC}"
        ((i++))
    done
    echo ""
fi

if [[ ${#FAILED_SRRS[@]} -gt 0 ]]; then
    echo -e "${RED}${ERROR_SYMBOL} Failed SRRs:${NC}"
    local i=1
    for srr in "${FAILED_SRRS[@]}"; do
        echo -e "  ${GRAY}${i}.${NC} ${RED}$srr${NC}"
        ((i++))
    done
    echo ""
    echo -e "${YELLOW}${INFO_SYMBOL}${NC} Check error log for details: ${UNDERLINE}$ERROR_LOG${NC}"
fi

echo "All results saved in: $OUTDIR"
echo "  BAM files: $OUTDIR/bam/"
echo "  Mitochondrial sequences: $OUTDIR/mito_fasta/*_mito_sequences.fasta"
echo "Processing logs:"
echo "  Success log: $SUCCESS_LOG"
echo "  Error log: $ERROR_LOG"

# Final storage monitoring
monitor_storage_usage

# Google Drive Upload Section
handle_google_drive_upload "$SUCCESSFUL"

# Finalize logs
finalize_logs "$TOTAL_PROCESSED" "$SUCCESSFUL" "$FAILED"

# Exit with appropriate code
if [[ $FAILED -gt 0 ]]; then
    echo "WARNING: Some SRR entries failed. Check logs for details."
    exit 1
else
    echo "All SRR entries processed successfully!"
    exit 0
fi
