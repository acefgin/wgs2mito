#!/usr/bin/env bash
# Robust, Resumable Mitochondrial Sequence Extraction Pipeline
# 
# This script implements a robust, resumable pipeline that fans out SRA accessions across CPU cores:
# 1. FAST PATH: Pull mt-mapped reads via sam-dump --aligned-region (tries multiple mt contig names)
# 2. FALLBACK: FASTQ → minimap2 realignment to subspecies mtDNA
# 3. OPTIONAL: Dedup + call + consensus
# 4. Runs concurrently with safe per-job temp dirs, logging, disk-space guards, and retries
#
# Features:
# - AWS S3 optimization for better connectivity: https://registry.opendata.aws/ncbi-sra/
# - Robust retry mechanisms with exponential backoff
# - Per-job temporary directories with automatic cleanup
# - Disk space monitoring and guards
# - Resumable operations with checkpoint system
# - Environment toggles for runtime configuration
# - Optional consensus calling and duplicate removal
# - Comprehensive error handling and progress monitoring
# - Streaming data processing to minimize local storage requirements
# - Modular architecture for maintainability

# Manual error handling (removed strict set -euo pipefail for better control)
# We'll handle errors manually throughout the pipeline for more robust operation
set -o pipefail  # Keep pipeline failure detection but allow manual error handling

###========================
### USER SETTINGS (Environment Toggles)
###========================
# Configuration is now handled in config_setup.sh module for consistency
# All environment variables can be overridden before running the script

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
        if source "$module_path"; then
            echo "✓ Module loaded: $module_name"
        else
            echo "✗ ERROR: Failed to load module: $module_name"
            echo "Module path: $module_path"
            exit 1
        fi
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

# Note: Utility functions moved to tools_check.sh module for better separation of concerns

# ============================================================================
# MAIN PIPELINE EXECUTION
# ============================================================================

# Initialize all configuration and environment
print_header "INITIALIZING PIPELINE ENVIRONMENT"
if ! initialize_configuration; then
    echo "FATAL: Failed to initialize configuration"
    exit 1
fi

# Initialize logging
if ! initialize_logs; then
    echo "FATAL: Failed to initialize logging"
    exit 1
fi

# Check tool availability 
if ! initialize_tools; then
    echo "FATAL: Failed to initialize tools"
    exit 1
fi

# Setup SRA configuration and put SRA cache on configured volume
if ! initialize_sra; then
    echo "FATAL: Failed to initialize SRA configuration"
    exit 1
fi

# Configure SRA cache location (only if not already configured by container entrypoint)
if command -v vdb-config >/dev/null 2>&1 && [[ -z "${VDB_CONFIG_NO_USER_SETTINGS:-}" ]]; then
    echo "Configuring SRA cache location: $SRA_CACHE"
    vdb-config --set /repository/user/main/public/root="$SRA_CACHE" >/dev/null 2>&1 || true
else
    echo "SRA cache configuration: Using container/environment settings"
    echo "SRA cache location: $SRA_CACHE"
fi

# Check initial disk space (function now in tools_check.sh module)
if ! check_initial_disk_space; then
    echo "FATAL: Disk space check failed"
    exit 1
fi

# Display current configuration
print_section "PIPELINE CONFIGURATION"
echo -e "${BOLD}Enhanced Pipeline Configuration:${NC}"
echo -e "  ${CYAN}THREADS_PER_JOB:${NC} $THREADS_PER_JOB"
echo -e "  ${CYAN}PARALLEL_JOBS:${NC} $PARALLEL_JOBS"
echo -e "  ${CYAN}ENABLE_UNIFIED_PARALLEL:${NC} $([[ "$ENABLE_UNIFIED_PARALLEL" == "true" ]] && echo "${GREEN}enabled${NC} (sam-dump + fasterq-dump simultaneously)" || echo "${YELLOW}disabled${NC} (sequential phases)")"
echo -e "  ${CYAN}CALL_CONSENSUS:${NC} $([[ "$CALL_CONSENSUS" == "1" ]] && echo "${GREEN}enabled (GATK-style)${NC}" || echo "${RED}disabled${NC}")"
echo -e "  ${CYAN}MARKDUP:${NC} $([[ "$MARKDUP" == "1" ]] && echo "${GREEN}enabled${NC}" || echo "${RED}disabled${NC}")"
echo -e "  ${CYAN}FAST_PATH_ONLY:${NC} $([[ "$FAST_PATH_ONLY" == "1" ]] && echo "${YELLOW}true${NC} (no FASTQ fallback)" || echo "${GREEN}false${NC} (FASTQ fallback allowed)")"
echo -e "  ${CYAN}STREAMING_FIRST:${NC} $([[ "$STREAMING_FIRST" == "1" ]] && echo "${GREEN}enabled${NC} (minimize downloads)" || echo "${YELLOW}disabled${NC}")"
echo -e "  ${CYAN}USE_AWS_S3:${NC} $([[ "$USE_AWS_S3" == "1" ]] && echo "${GREEN}enabled${NC} (better performance)" || echo "${YELLOW}disabled${NC}")"
echo -e "  ${CYAN}QUALITY_THRESHOLD:${NC} $QUALITY_THRESHOLD"
echo -e "  ${CYAN}MIN_FREE_GB:${NC} $MIN_FREE_GB GB"
echo -e "  ${CYAN}MAX_RETRIES:${NC} $MAX_RETRIES"
echo -e "  ${CYAN}SRA_CACHE:${NC} $SRA_CACHE"
echo ""

# Export all required variables for parallel processing
export_parallel_environment() {
    # Core configuration
    export OUTDIR REF ERROR_LOG SUCCESS_LOG TMPDIR TMP TEMP MOUNT
    export USE_COLORS PROGRESS_UPDATE_INTERVAL USE_UNICODE
    export FASTERQ_TEMP_DIR FASTERQ_OUTPUT_DIR
    export ENABLE_GOOGLE_DRIVE AUTO_UPLOAD_GDRIVE
    export ENABLE_ALIGNMENT_MODE ALIGNMENT_MODE SUBSPECIES_REF PREFERRED_ALIGNER
    export ENABLE_SUBSPECIES_DETECTION THREADS
    
    # Enhanced pipeline configuration with streaming optimizations
    export THREADS_PER_JOB CALL_CONSENSUS MARKDUP FAST_PATH_ONLY
    export MIN_FREE_GB MAX_RETRIES RETRY_DELAY SRA_CACHE
    export STREAMING_FIRST USE_AWS_S3 QUALITY_THRESHOLD
    export PARALLEL_JOBS ENABLE_UNIFIED_PARALLEL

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
    export VDB_CONFIG VDB_TEMPDIR NCBI_VDB_CACHE_SIZE NCBI_VDB_TMPDIR
    
    # Export S3 URLs associative array for parallel processing
    declare -p SRR_S3_URLS 2>/dev/null | sed 's/declare -A/declare -gA/' | bash 2>/dev/null || true
}

export_parallel_environment

# Export all module functions for parallel processing
export_module_functions() {
    # Core processing functions
    export -f process_one_srr              # Unified robust worker function
    export -f process_bam_to_consensus      # Common post-processing
    export -f detect_mito_contigs          # Auto-detection utility
    
    # Configuration functions
    export -f select_subspecies_reference
    export -f get_mt_region_name
    
    # SRA management functions
    export -f check_data_access_page
    export -f check_sra_alignments
    export -f cleanup_failed_srr
    export -f cleanup_header_cache
    
    # Utility functions (now in tools_check.sh)
    export -f safe_execute
    export -f require_free_gb
    export -f retry
    export -f check_initial_disk_space
    export -f setup_reference_index
    
    # Logging functions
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
    
    # Parallel processing functions
    export -f process_srr_parallel          # Unified parallel worker
    export -f show_parallel_progress
    export -f process_srr_batch_unified     # Unified batch processing for mixed types
    export -f show_unified_progress         # Progress monitoring for mixed types
    
    # Google Drive functions
    export -f setup_google_drive
    export -f upload_to_google_drive
    export -f ask_google_drive_upload
    export -f handle_google_drive_upload
    
    # Legacy functions (deprecated but kept for compatibility)
    export -f process_aligned_srr           # Redirects to process_one_srr
    export -f process_nonaligned_srr        # Redirects to process_one_srr
    export -f extract_mito_with_sam_dump    # Deprecated
    export -f extract_mito_with_minimap2_streaming  # Deprecated
    export -f extract_mito_adaptive_streaming       # Deprecated
    export -f extract_mito_original_fastq           # Deprecated
    export -f extract_mito_with_fastq               # Deprecated
}

export_module_functions

# S3 Direct Download Function for alignment files (BAM, CRAM, etc.)
download_s3_alignment() {
    local srr="$1"
    local output_file="$2"
    local s3_urls="$3"
    
    echo "  ${BLUE}${INFO_SYMBOL}${NC} Attempting S3 direct download for $srr..."
    
    # Parse S3 URLs and find alignment files (BAM, CRAM, SAM)
    local alignment_url=""
    local file_type=""
    
    # Priority order: BAM > CRAM > SAM
    for url in $s3_urls; do
        if [[ "$url" =~ \.bam$ ]]; then
            alignment_url="$url"
            file_type="BAM"
            break
        fi
    done
    
    # If no BAM found, look for CRAM
    if [[ -z "$alignment_url" ]]; then
        for url in $s3_urls; do
            if [[ "$url" =~ \.cram$ ]]; then
                alignment_url="$url"
                file_type="CRAM"
                break
            fi
        done
    fi
    
    # If no CRAM found, look for SAM
    if [[ -z "$alignment_url" ]]; then
        for url in $s3_urls; do
            if [[ "$url" =~ \.sam$ ]]; then
                alignment_url="$url"
                file_type="SAM"
                break
            fi
        done
    fi
    
    if [[ -z "$alignment_url" ]]; then
        echo "  ${YELLOW}${WARNING_SYMBOL}${NC} No alignment files (BAM/CRAM/SAM) found in S3 URLs, falling back to sam-dump"
        return 1
    fi
    
    echo "  ${PROCESSING_SYMBOL} Downloading $file_type from S3: $alignment_url"
    
    # Download with retry mechanism
    local max_attempts=3
    local attempt=1
    
    while [[ $attempt -le $max_attempts ]]; do
        if timeout 300 curl -L -f -o "$output_file" "$alignment_url" 2>/dev/null; then
            if [[ -s "$output_file" ]]; then
                # Verify it's a valid alignment file based on type
                local validation_success=false
                case "$file_type" in
                    "BAM")
                        if samtools quickcheck "$output_file" 2>/dev/null; then
                            validation_success=true
                        fi
                        ;;
                    "CRAM")
                        # CRAM files also work with samtools quickcheck
                        if samtools quickcheck "$output_file" 2>/dev/null; then
                            validation_success=true
                        fi
                        ;;
                    "SAM")
                        # Basic SAM validation - check for header
                        if head -1 "$output_file" | grep -q "^@" 2>/dev/null; then
                            validation_success=true
                        fi
                        ;;
                esac
                
                if [[ "$validation_success" == "true" ]]; then
                    echo "  ${GREEN}${SUCCESS_SYMBOL}${NC} Successfully downloaded $file_type from S3 ($(du -h "$output_file" | cut -f1))"
                    return 0
                else
                    echo "  ${YELLOW}${WARNING_SYMBOL}${NC} Downloaded file failed $file_type validation"
                    rm -f "$output_file"
                fi
            else
                echo "  ${YELLOW}${WARNING_SYMBOL}${NC} Downloaded file is empty"
                rm -f "$output_file"
            fi
        else
            echo "  ${YELLOW}${WARNING_SYMBOL}${NC} S3 download attempt $attempt failed"
        fi
        
        ((attempt++))
        if [[ $attempt -le $max_attempts ]]; then
            echo "  ${PROCESSING_SYMBOL} Retrying S3 download in 5 seconds..."
            sleep 5
        fi
    done
    
    echo "  ${RED}${ERROR_SYMBOL}${NC} S3 direct download failed after $max_attempts attempts"
    return 1
}

# Export S3 download function for parallel processing
export -f download_s3_alignment

# Note: Functions moved to modules for better separation of concerns

# Initialize global counters
declare -i TOTAL_PROCESSED=0
declare -i SUCCESSFUL=0
declare -i FAILED=0
declare -a FAILED_SRRS=()
declare -a SUCCESSFUL_SRRS=()
declare -a ALIGNED_SRRS=()
declare -a NONALIGNED_SRRS=()
declare -A SRR_S3_URLS=()  # Store S3 URLs for direct download

# ============================================================================
# MAIN PROCESSING PHASES
# ============================================================================

# PHASE 1: Scan all SRRs and separate them into aligned/non-aligned lists
print_header "PHASE 1: SCANNING SRRs FOR ALIGNMENT DATA"

# Note: Using manual error handling throughout pipeline

# Debug: Show what input file we're using
input_file="${1:-$DEFAULT_ACCESSION_LIST}"
# echo "Debug: Using input file: $input_file"
# echo "Debug: File exists check: $(test -f "$input_file" && echo "YES" || echo "NO")"
if [[ -f "$input_file" ]]; then
    # echo "Debug: File contents:"
    # if cat "$input_file" | head -5; then
    #     echo "Debug: File read successful"
    # else
    #     echo "Debug: File read failed, but continuing..."
    # fi
    true  # File exists, continue
else
    echo "ERROR: Input file not found: $input_file"
    echo "Available files in /data:"
    ls -la /data/ 2>/dev/null || echo "  /data directory not accessible"
    echo "FATAL: Cannot proceed without input file. Exiting..."
    exit 1
fi

# echo "Debug: About to start while loop..."

declare -i TOTAL_SRRS=0

while read -r SRR; do
  # echo "Debug: Read SRR line: '$SRR'"
  
  # Skip empty lines and comments
  [[ -z "$SRR" || "$SRR" =~ ^#.*$ ]] && continue
  
  ((TOTAL_SRRS++))
#   echo "Debug: Processing SRR $TOTAL_SRRS: $SRR"
  echo -e "\n${BOLD}Checking Run $SRR${NC} ${GRAY}($TOTAL_SRRS)${NC} for alignment data and S3 URLs..."
  
  # Check data access page first (faster and provides S3 URLs)
  local has_alignment_data=false
  local s3_urls=""
  
  if check_data_access_page "$SRR"; then
    has_alignment_data=true
    # Extract S3 URLs if available
    local s3_var_name="S3_URLS_${SRR//-/_}"
    if [[ -n "${!s3_var_name:-}" ]]; then
      s3_urls="${!s3_var_name}"
      SRR_S3_URLS["$SRR"]="$s3_urls"
      echo -e "  ${BLUE}${INFO_SYMBOL}${NC} S3 direct download URLs available for $SRR"
    fi
  else
    # Fallback to traditional sam-dump check if data access page fails
    echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} Data access page check failed, trying sam-dump verification..."
    if check_sra_alignments "$SRR"; then
      has_alignment_data=true
    else
      has_alignment_data=false
    fi
  fi
  
  if [[ "$has_alignment_data" == "true" ]]; then
    if [[ -n "$s3_urls" ]]; then
      echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} Has alignment data + S3 URLs ${ARROW_SYMBOL} will use ${CYAN}S3 direct download${NC} approach (BAM/CRAM/SAM)"
    else
      echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} Has alignment data ${ARROW_SYMBOL} will use ${CYAN}sam-dump${NC} approach"
    fi
    ALIGNED_SRRS+=("$SRR")
  else
    echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} No alignment data ${ARROW_SYMBOL} will require ${CYAN}fasterq-dump${NC} approach"
    NONALIGNED_SRRS+=("$SRR")
  fi
  
  # Ensure all background processes are cleaned up
  sleep 0.5
done < "$input_file"

# Continue with manual error handling (no strict mode re-enabling)

print_section "SCAN RESULTS"
echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Scan complete!"
echo -e "  ${BOLD}Total SRRs:${NC} ${BRIGHT_BLUE}$TOTAL_SRRS${NC}"
echo -e "  ${BOLD}With alignment data:${NC} ${GREEN}${#ALIGNED_SRRS[@]}${NC} ${GRAY}(sam-dump/S3 approach)${NC}"
echo -e "  ${BOLD}Without alignment data:${NC} ${YELLOW}${#NONALIGNED_SRRS[@]}${NC} ${GRAY}(fasterq-dump approach)${NC}"

# Count SRRs with S3 URLs
local s3_count=0
for srr in "${ALIGNED_SRRS[@]}"; do
    if [[ -n "${SRR_S3_URLS[$srr]:-}" ]]; then
        ((s3_count++))
    fi
done

if [[ $s3_count -gt 0 ]]; then
    echo -e "  ${BOLD}With S3 direct download:${NC} ${BLUE}$s3_count${NC} ${GRAY}(BAM/CRAM/SAM optimized download)${NC}"
fi
echo ""

# Save non-aligned SRRs to a file
if [[ ${#NONALIGNED_SRRS[@]} -gt 0 ]]; then
    printf "%s\n" "${NONALIGNED_SRRS[@]}" > "$OUTDIR/nonaligned_srrs.txt"
    echo "Non-aligned SRRs list saved to: $OUTDIR/nonaligned_srrs.txt"
fi

# PHASE 2: Unified Parallel Processing - Process both aligned and non-aligned SRRs simultaneously
process_nonaligned_permission=true
if [[ ${#NONALIGNED_SRRS[@]} -gt 0 ]]; then
    if ! ask_user_permission "${#NONALIGNED_SRRS[@]}"; then
        process_nonaligned_permission=false
        echo ""
        echo "User chose not to process non-aligned SRRs."
        echo "You can process them later by running this script again"
        echo "using the saved list: $OUTDIR/nonaligned_srrs.txt"
        echo ""
    fi
fi

# Check if we have any SRRs to process
total_to_process=0
if [[ ${#ALIGNED_SRRS[@]} -gt 0 ]]; then
    total_to_process=$((total_to_process + ${#ALIGNED_SRRS[@]}))
fi
if [[ ${#NONALIGNED_SRRS[@]} -gt 0 && "$process_nonaligned_permission" == "true" ]]; then
    total_to_process=$((total_to_process + ${#NONALIGNED_SRRS[@]}))
fi

if [[ $total_to_process -gt 0 ]]; then
    # Check if unified parallel processing is enabled
    if [[ "$ENABLE_UNIFIED_PARALLEL" == "true" && ${#ALIGNED_SRRS[@]} -gt 0 && ${#NONALIGNED_SRRS[@]} -gt 0 && "$process_nonaligned_permission" == "true" ]]; then
        # Use unified parallel processing when we have both types and it's enabled
        print_header "PHASE 2: UNIFIED PARALLEL PROCESSING - PROCESSING ALL SRRs SIMULTANEOUSLY"
        echo -e "Processing ${BRIGHT_BLUE}$total_to_process${NC} SRRs using unified parallel pipeline:"
        echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} ${BRIGHT_BLUE}${#ALIGNED_SRRS[@]}${NC} SRRs with alignment data ${GRAY}(sam-dump approach)${NC}"
        echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} ${BRIGHT_BLUE}${#NONALIGNED_SRRS[@]}${NC} SRRs without alignment data ${GRAY}(fasterq-dump approach)${NC}"
        echo -e "${BLUE}${INFO_SYMBOL}${NC} ${BLUE}Using optimized unified parallel processing for maximum resource utilization${NC}"
        echo ""
        
        # Process both types simultaneously using unified parallel processing
        process_srr_batch_unified "ALIGNED_SRRS" "NONALIGNED_SRRS" "$process_nonaligned_permission"
        
        print_section "UNIFIED PARALLEL PROCESSING COMPLETE"
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Processed ${BRIGHT_BLUE}$total_to_process${NC} SRRs using unified parallel pipeline"
        echo -e "  ${GREEN}Successful:${NC} ${BRIGHT_GREEN}$SUCCESSFUL${NC}"
        echo -e "  ${RED}Failed:${NC} ${BRIGHT_RED}$FAILED${NC}"
        echo ""
    else
        # Fall back to sequential phase processing
        if [[ "$ENABLE_UNIFIED_PARALLEL" != "true" ]]; then
            echo -e "${YELLOW}${INFO_SYMBOL}${NC} Unified parallel processing disabled, using sequential phases"
        else
            echo -e "${YELLOW}${INFO_SYMBOL}${NC} Using sequential phase processing (only one job type or unified disabled)"
        fi
        
        # PHASE 2A: Process aligned SRRs first
        if [[ ${#ALIGNED_SRRS[@]} -gt 0 ]]; then
            print_header "PHASE 2A: PROCESSING SRRs WITH EXISTING ALIGNMENT DATA"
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

        # PHASE 2B: Process non-aligned SRRs if permitted
        if [[ ${#NONALIGNED_SRRS[@]} -gt 0 && "$process_nonaligned_permission" == "true" ]]; then
            print_header "PHASE 2B: PROCESSING NON-ALIGNED SRRs"
            echo -e "Processing ${BRIGHT_BLUE}${#NONALIGNED_SRRS[@]}${NC} SRRs without alignment data using alignment pipeline..."
            echo -e "${BLUE}${INFO_SYMBOL}${NC} ${BLUE}Using streaming fasterq-dump + real-time alignment for optimal accuracy${NC}"
            echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Streaming alignment may take longer but provides higher quality results."
            echo ""
            
            # Process non-aligned SRRs using the batch processing function
            process_srr_batch "nonaligned" "NONALIGNED_SRRS"
        fi
        
        print_section "SEQUENTIAL PROCESSING COMPLETE"
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Processed ${BRIGHT_BLUE}$total_to_process${NC} SRRs using sequential processing"
        echo -e "  ${GREEN}Successful:${NC} ${BRIGHT_GREEN}$SUCCESSFUL${NC}"
        echo -e "  ${RED}Failed:${NC} ${BRIGHT_RED}$FAILED${NC}"
        echo ""
    fi
else
    echo ""
    echo "No SRRs to process. Exiting..."
    echo ""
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
    i=1
    for srr in "${SUCCESSFUL_SRRS[@]}"; do
        echo -e "  ${GRAY}${i}.${NC} ${GREEN}$srr${NC}"
        ((i++))
    done
    echo ""
fi

if [[ ${#FAILED_SRRS[@]} -gt 0 ]]; then
    echo -e "${RED}${ERROR_SYMBOL} Failed SRRs:${NC}"
    i=1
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
echo "  SRA cache: $SRA_CACHE"
echo "  Temporary files: $TMPDIR"
echo "Processing logs:"
echo "  Success log: $SUCCESS_LOG"
echo "  Error log: $ERROR_LOG"

# Final storage monitoring
monitor_storage_usage

# Google Drive Upload Section
handle_google_drive_upload "$SUCCESSFUL"

# Finalize logs
finalize_logs "$TOTAL_PROCESSED" "$SUCCESSFUL" "$FAILED"

echo ""
print_section "ENHANCED USAGE EXAMPLES"
echo -e "${BOLD}Optimized configurations based on research findings:${NC}"
echo -e "  ${CYAN}# Maximum parallel performance (unified processing - NEW):${NC}"
echo -e "  ENABLE_UNIFIED_PARALLEL=true PARALLEL_JOBS=8 THREADS_PER_JOB=4 ./seqGet_aws.sh accessions.txt"
echo -e "  ${CYAN}# Maximum streaming performance (recommended for large datasets):${NC}"
echo -e "  STREAMING_FIRST=1 USE_AWS_S3=1 FAST_PATH_ONLY=1 ./seqGet_aws.sh accessions.txt"
echo -e "  ${CYAN}# High-quality mitochondrial variant calling:${NC}"
echo -e "  CALL_CONSENSUS=1 QUALITY_THRESHOLD=30 MARKDUP=1 ./seqGet_aws.sh accessions.txt"
echo -e "  ${CYAN}# Fast screening mode (alignment only, no variants):${NC}"
echo -e "  CALL_CONSENSUS=0 MARKDUP=0 FAST_PATH_ONLY=1 ./seqGet_aws.sh accessions.txt"
echo -e "  ${CYAN}# High-throughput unified mode with more resources:${NC}"
echo -e "  ENABLE_UNIFIED_PARALLEL=true THREADS_PER_JOB=8 STREAMING_FIRST=1 USE_AWS_S3=1 ./seqGet_aws.sh accessions.txt"
echo -e "  ${CYAN}# Conservative sequential mode for difficult samples:${NC}"
echo -e "  ENABLE_UNIFIED_PARALLEL=false FAST_PATH_ONLY=0 MAX_RETRIES=5 QUALITY_THRESHOLD=10 ./seqGet_aws.sh accessions.txt"
echo -e "  ${CYAN}# Custom storage and performance settings:${NC}"
echo -e "  MIN_FREE_GB=50 STREAMING_FIRST=0 ./seqGet_aws.sh accessions.txt"
echo ""

# Exit with appropriate code
if [[ $FAILED -gt 0 ]]; then
    echo "WARNING: Some SRR entries failed. Check logs for details."
    exit 1
else
    echo "All SRR entries processed successfully!"
    exit 0
fi
