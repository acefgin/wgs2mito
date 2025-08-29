#!/usr/bin/env bash
# Adaptive Mitochondrial Sequence Extraction Pipeline (Alignment-Free Version)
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
#
# Remove strict error handling for the main script - we'll handle errors manually
set -uo pipefail

# ============================================================================
# CONFIGURATION SECTION
# ============================================================================
# Main configuration - modify these variables as needed
# Use mounted volume directory for container compatibility
OUTDIR="${OUTDIR:-/pipeline/results}"
REF="${REF:-/pipeline/reference/reference_mt.fasta}"
ERROR_LOG="$OUTDIR/processing_errors.log"
SUCCESS_LOG="$OUTDIR/processing_success.log"

# Parallel processing configuration
PARALLEL_JOBS="${PARALLEL_JOBS:-$(nproc)}"
THREADS_PER_JOB="${THREADS_PER_JOB:-2}"
ENABLE_PARALLEL="${ENABLE_PARALLEL:-true}"

# Storage configuration - use mounted storage for temporary files
if [[ -d "/mnt/data1" ]]; then
    export MOUNT="/mnt/data1"
    export TMPDIR="/mnt/data1/tmp"
    export TMP="/mnt/data1/tmp"
    export TEMP="/mnt/data1/tmp"
    # Create temp directory if it doesn't exist
    mkdir -p "$TMPDIR"
    echo "Using large storage for temporary files: $TMPDIR"
elif [[ -d "/pipeline/results" ]]; then
    export MOUNT="/pipeline/results"
    export TMPDIR="/pipeline/results/temp"  # FIX: This was missing in original
    export TMP="/pipeline/results/temp"
    export TEMP="/pipeline/results/temp"
    mkdir -p "$TMPDIR"
    echo "Using pipeline results for temporary files: $TMPDIR"
else
    export MOUNT="/tmp"
    export TMPDIR="/tmp"
    export TMP="/tmp"
    export TEMP="/tmp"
    echo "Warning: Using default /tmp for temporary files"
fi

# Set comprehensive tool-specific temp directories (avoids duplication later)
export SAMTOOLS_TEMP_DIR="$TMPDIR"
export BCFTOOLS_TEMP_DIR="$TMPDIR"
export JAVA_TMP_DIR="$TMPDIR"
export _JAVA_OPTIONS="-Djava.io.tmpdir=$TMPDIR"
export GZIP_TMPDIR="$TMPDIR"
export SORT_TMPDIR="$TMPDIR"

# Create organized subdirectories
mkdir -p "$TMPDIR"/{samtools,sra,parallel,monitor}
echo "Created organized temporary directories in: $TMPDIR"

# Pipeline configuration
DEFAULT_ACCESSION_LIST="../data/accession_lst.txt"
THREADS=4  # Number of threads for alignment
CONSENSUS_ORGANISM="Mus musculus"
CONSENSUS_SEQUENCE_ID="NC_005089.1"

# Display configuration
USE_COLORS=true  # Set to false to disable color output
PROGRESS_UPDATE_INTERVAL=5  # Seconds between progress updates
USE_UNICODE=true  # Set to false to disable unicode symbols

# Alignment mode configuration - DEFAULT PIPELINE USES ALIGNMENT
ENABLE_ALIGNMENT_MODE="${ENABLE_ALIGNMENT_MODE:-true}"  # Default: true - alignment-based mitochondrial extraction
ALIGNMENT_MODE="${ALIGNMENT_MODE:-adaptive}"  # streaming, adaptive (default: adaptive for best results)
SUBSPECIES_REF="${SUBSPECIES_REF:-auto}"  # auto, musculus, castaneus, domesticus
PREFERRED_ALIGNER="${PREFERRED_ALIGNER:-minimap2}"  # minimap2, bwa (default: minimap2 for speed)
ENABLE_SUBSPECIES_DETECTION="${ENABLE_SUBSPECIES_DETECTION:-true}"  # Auto-detect subspecies from metadata

# Google Drive upload configuration
ENABLE_GOOGLE_DRIVE="${ENABLE_GOOGLE_DRIVE:-true}"  # Set to false to disable Google Drive upload feature
AUTO_UPLOAD_GDRIVE="${AUTO_UPLOAD_GDRIVE:-false}"  # Set to true to automatically upload without asking
GDRIVE_SCRIPT_PATH="${GDRIVE_SCRIPT_PATH:-$(dirname "$0")/upload_to_gdrive.sh}"  # Path to upload_to_gdrive.sh script
GDRIVE_PARENT_FOLDER="${GDRIVE_PARENT_FOLDER:-}"  # Google Drive folder ID to upload to (optional)
GDRIVE_SHARED_DRIVE="${GDRIVE_SHARED_DRIVE:-false}"  # Set to true if uploading to a Shared Drive

# Tool availability cache (populated by check_tool_availability)
declare -A TOOLS_AVAILABLE

# Initialize counters
declare -i TOTAL_PROCESSED=0
declare -i SUCCESSFUL=0
declare -i FAILED=0
declare -a FAILED_SRRS=()
declare -a SUCCESSFUL_SRRS=()
declare -a ALIGNED_SRRS=()
declare -a NONALIGNED_SRRS=()

# Note: Thread-safe counters are now managed through file-based atomic functions

# Color and formatting functions (define early so they can be used throughout)
setup_colors() {
    # Define all color variables
    local colors=(RED GREEN YELLOW BLUE PURPLE CYAN WHITE GRAY NC BRIGHT_RED BRIGHT_GREEN BRIGHT_YELLOW BRIGHT_BLUE BRIGHT_PURPLE BRIGHT_CYAN BG_RED BG_GREEN BG_YELLOW BG_BLUE BOLD DIM UNDERLINE BLINK REVERSE CLEAR_LINE)
    
    if [[ "$USE_COLORS" == "true" ]]; then
        # Set color codes
        export RED='\033[0;31m' GREEN='\033[0;32m' YELLOW='\033[1;33m' BLUE='\033[0;34m' PURPLE='\033[0;35m' CYAN='\033[0;36m' WHITE='\033[1;37m' GRAY='\033[0;90m' NC='\033[0m'
        export BRIGHT_RED='\033[1;31m' BRIGHT_GREEN='\033[1;32m' BRIGHT_YELLOW='\033[1;33m' BRIGHT_BLUE='\033[1;34m' BRIGHT_PURPLE='\033[1;35m' BRIGHT_CYAN='\033[1;36m'
        export BG_RED='\033[41m' BG_GREEN='\033[42m' BG_YELLOW='\033[43m' BG_BLUE='\033[44m'
        export BOLD='\033[1m' DIM='\033[2m' UNDERLINE='\033[4m' BLINK='\033[5m' REVERSE='\033[7m' CLEAR_LINE='\033[K'
    else
        # No colors - set all to empty
        for var in "${colors[@]}"; do export $var=''; done
    fi
    
    # Set symbols based on unicode preference
    if [[ "$USE_COLORS" == "true" && "$USE_UNICODE" == "true" ]]; then
        export SUCCESS_SYMBOL='✓' ERROR_SYMBOL='✗' WARNING_SYMBOL='⚠' INFO_SYMBOL='ℹ' PROCESSING_SYMBOL='●' ARROW_SYMBOL='→' CHECK_SYMBOL='✔' CROSS_SYMBOL='✘' PROGRESS_SYMBOL='⟳' GEAR_SYMBOL='⚙'
    else
        export SUCCESS_SYMBOL='[OK]' ERROR_SYMBOL='[ERR]' WARNING_SYMBOL='[WARN]' INFO_SYMBOL='[INFO]' PROCESSING_SYMBOL='[PROC]' ARROW_SYMBOL='->' CHECK_SYMBOL='[DONE]' CROSS_SYMBOL='[FAIL]' PROGRESS_SYMBOL='[PROG]' GEAR_SYMBOL='[WORK]'
    fi
}

print_header() {
    local title="$1"
    local width=60
    local border=$(printf "%-${width}s" "" | tr ' ' '=')
    
    echo -e "\n${BRIGHT_CYAN}$border${NC}"
    echo -e "${BRIGHT_CYAN}$title${NC}"
    echo -e "${BRIGHT_CYAN}$border${NC}"
}

print_section() {
    local title="$1"
    local width=50
    local border=$(printf "%-${width}s" "" | tr ' ' '-')
    
    echo -e "\n${CYAN}$border${NC}"
    echo -e "${CYAN}$title${NC}"
    echo -e "${CYAN}$border${NC}"
}

# Subspecies reference selection function
select_subspecies_reference() {
    local srr="$1"
    
    if [[ "$SUBSPECIES_REF" == "auto" && "$ENABLE_SUBSPECIES_DETECTION" == "true" ]]; then
        # Try to detect subspecies from SRA metadata or sample name
        # This is a simplified detection - can be enhanced with actual SRA metadata parsing
        case "$srr" in
            *musculus*|*MUSCULUS*) echo "/pipeline/reference/NC_010339.1 M.m.musculus.fasta" ;;
            *castaneus*|*CASTANEUS*) echo "/pipeline/reference/NC_012387.1 M.m.castaneus.fasta" ;;
            *domesticus*|*DOMESTICUS*) echo "/pipeline/reference/NC_006914.1 M.m.domesticus.fasta" ;;
            *) echo "$REF" ;;  # Fallback to default reference
        esac
    else
        case "$SUBSPECIES_REF" in
            "musculus") echo "/pipeline/reference/NC_010339.1 M.m.musculus.fasta" ;;
            "castaneus") echo "/pipeline/reference/NC_012387.1 M.m.castaneus.fasta" ;;
            "domesticus") echo "/pipeline/reference/NC_006914.1 M.m.domesticus.fasta" ;;
            "auto") echo "$REF" ;;  # Fallback to default
            *) echo "$REF" ;;  # Use default reference for any other value
        esac
    fi
}

# Get mitochondrial region name from reference file
get_mt_region_name() {
    local ref_file="$1"
    if [[ -f "$ref_file" ]]; then
        # Extract the actual chromosome/contig name from reference
        grep "^>" "$ref_file" | head -1 | sed 's/^>//' | cut -d' ' -f1
    else
        echo "chrM"  # Default fallback
    fi
}

# Initialize colors and symbols FIRST
setup_colors

# Create output directories (no VCF directory needed in alignment-free mode)
mkdir -p "$OUTDIR"/{bam,mito_fasta}

# Configure SRA tools to use mounted volume for caching (optimized approach)
print_section "SRA CONFIGURATION"
echo -e "${BLUE}${INFO_SYMBOL}${NC} Configuring SRA tools to use mounted volume for efficient caching..."

# Create SRA settings file on mounted volume for proper cache management
export NCBI_SETTINGS="${MOUNT}/.ncbi/user-settings.mkfg"
mkdir -p "${MOUNT}/.ncbi" "${MOUNT}/ncbi-cache" "${MOUNT}/ncbi-cache-process"

# Write optimized SRA settings file that pins cache to the mounted volume
cat > "${NCBI_SETTINGS}" <<EOF
/repository/user/main/public/cache-enabled = "true"
/repository/user/main/public/root = "${MOUNT}/ncbi-cache"
/repository/user/main/local-root = "${MOUNT}/ncbi-cache-process"
EOF

echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} Created SRA settings file: ${CYAN}${NCBI_SETTINGS}${NC}"

# SRA runtime directories (all on the mount)
export SRA_CACHEDIR="${MOUNT}/ncbi-cache-process"
export NCBI_HOME="${MOUNT}"
export VDB_ROOT="${MOUNT}/ncbi-cache-process"
export SRA_NO_AUTO_DOWNLOAD=1
export NCBI_VDB_QUALITY=R

# Verify SRA configuration and show cache locations
if command -v vdb-config >/dev/null 2>&1; then
    echo -e "  ${PROCESSING_SYMBOL} Verifying SRA configuration..."
    
    # Show current settings to confirm our configuration is active
    cache_root=$(vdb-config --list 2>/dev/null | grep '/repository/user/main/public/root' | cut -d'=' -f2 | tr -d ' "' 2>/dev/null || echo "not_set")
    if [[ "$cache_root" == *"${MOUNT}"* ]]; then
        echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} SRA cache properly configured on mounted volume: ${CYAN}$cache_root${NC}"
    else
        echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} SRA configuration may not be active, cache root: $cache_root"
    fi
else
    echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} vdb-config not available, relying on NCBI_SETTINGS file"
fi

# Set process-specific cache directory for additional belt-and-suspenders
SRA_CACHE_DIR="${MOUNT}/ncbi-cache-process/cache-$$"
mkdir -p "$SRA_CACHE_DIR"

# Create fasterq-dump specific temp directories on mounted volume
echo -e "  ${PROCESSING_SYMBOL} Setting up fasterq-dump temp directories..."
export FASTERQ_TEMP_DIR="${MOUNT}/tmp/fasterq"
export FASTERQ_OUTPUT_DIR="${OUTDIR}/mito_fasta"
mkdir -p "$FASTERQ_TEMP_DIR" "$FASTERQ_OUTPUT_DIR"

echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} Configured SRA tools to use mounted volume for all caching and temp operations"
echo -e "    ${CYAN}Cache directory:${NC} ${MOUNT}/ncbi-cache"
echo -e "    ${CYAN}Process cache:${NC} ${MOUNT}/ncbi-cache-process"
echo -e "    ${CYAN}fasterq-dump temp:${NC} ${FASTERQ_TEMP_DIR}"

# Comprehensive cleanup function for SRA cache and temp files (optimized for mounted volume)
cleanup_sra_cache() {
    echo "  Cleaning up SRA cache and temporary files..."
    
    # Clean up process-specific cache directory (on mounted volume)
    rm -rf "${SRA_CACHE_DIR}" 2>/dev/null || true
    
    # Clean up fasterq-dump temp directories (on mounted volume)
    rm -rf "${FASTERQ_TEMP_DIR}/"* 2>/dev/null || true
    
    # Clean up any remaining process-specific temp directories
    rm -rf "${MOUNT}/ncbi-cache-process/cache-"* 2>/dev/null || true
    rm -rf "${MOUNT}/tmp/fasterq/"* 2>/dev/null || true
    
    # Remove any temporary files that might have been created in /tmp (safety net)
    rm -rf /tmp/sra* 2>/dev/null || true
    rm -rf /tmp/ncbi* 2>/dev/null || true
    rm -rf /tmp/fasterq* 2>/dev/null || true
    rm -rf /tmp/*sam* 2>/dev/null || true
    rm -rf /tmp/*bam* 2>/dev/null || true
    
    # Clean up any old-style cache directories in the current working directory
    rm -rf ./sra 2>/dev/null || true
    rm -rf ./ncbi 2>/dev/null || true
    rm -rf ./.ncbi 2>/dev/null || true
    
    echo "  SRA cache cleanup completed (kept permanent cache on mounted volume)"
}

# Set up trap to clean up cache on script exit
trap cleanup_sra_cache EXIT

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
    
    local fasta_files=($(find "$source_dir" -name "*_mito_sequences.fasta" -type f 2>/dev/null))
    if [[ ${#fasta_files[@]} -eq 0 ]]; then
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} No FASTA files found in $source_dir"
        return 1
    fi
    
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Found ${BOLD}${#fasta_files[@]}${NC} FASTA files to upload"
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
    echo "Would you like to upload the generated FASTA files to Google Drive?"
    echo ""
    echo "This will:"
    echo "  - Upload all *_mito_sequences.fasta files using OAuth authentication"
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

# Storage monitoring functions
check_storage_usage() {
    local location="$1"
    local description="$2"
    
    if [[ -d "$location" ]]; then
        local usage=$(df -h "$location" 2>/dev/null | tail -1 | awk '{print $5}' | sed 's/%//')
        local available=$(df -h "$location" 2>/dev/null | tail -1 | awk '{print $4}')
        local used_space=$(df -h "$location" 2>/dev/null | tail -1 | awk '{print $3}')
        
        echo -e "  ${INFO_SYMBOL} ${description}: ${BOLD}${used_space}${NC} used, ${BOLD}${available}${NC} available (${usage}% full)"
        
        # Warning thresholds
        if [[ $usage -gt 90 ]]; then
            echo -e "  ${RED}${WARNING_SYMBOL}${NC} ${RED}CRITICAL: ${description} is ${usage}% full!${NC}"
            return 2
        elif [[ $usage -gt 80 ]]; then
            echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} ${YELLOW}WARNING: ${description} is ${usage}% full${NC}"
            return 1
        fi
    else
        echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} Cannot check storage for $location (not accessible)"
    fi
    return 0
}

monitor_storage_usage() {
    echo -e "\n${CYAN}=== STORAGE USAGE MONITORING ===${NC}"
    
    check_storage_usage "/" "Root filesystem (/dev/root)"
    check_storage_usage "/tmp" "Temp directory"
    check_storage_usage "$TMPDIR" "Configured temp directory"
    
    if [[ -d "/mnt/data1" ]]; then
        check_storage_usage "/mnt/data1" "Large storage mount"
    fi
    
    if [[ -d "$OUTDIR" ]]; then
        check_storage_usage "$OUTDIR" "Output directory"
    fi
    
    # Check for any large files in /tmp that might be ours
    local large_tmp_files=$(find /tmp -maxdepth 2 -size +100M -type f 2>/dev/null | head -5)
    if [[ -n "$large_tmp_files" ]]; then
        echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} Large files found in /tmp:"
        echo "$large_tmp_files" | while read -r file; do
            local size=$(ls -lh "$file" 2>/dev/null | awk '{print $5}')
            echo -e "    ${GRAY}$file${NC} (${size})"
        done
    fi
    
    echo -e "${CYAN}==============================${NC}\n"
}

# Function to check tool availability and cache results
check_tool_availability() {
    print_section "TOOL AVAILABILITY CHECK"
    
    local required_tools=("samtools" "bcftools")
    local sra_tools=("sam-dump" "sra-stat" "fasterq-dump" "vdb-dump")
    local aligners=("bwa" "minimap2")
    
    echo -e "${BOLD}Required Tools:${NC}"
    # Check required tools
    for tool in "${required_tools[@]}"; do
        if command -v "$tool" >/dev/null 2>&1; then
            TOOLS_AVAILABLE["$tool"]=true
            echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} $tool ${GRAY}(required)${NC}"
        else
            TOOLS_AVAILABLE["$tool"]=false
            echo -e "  ${RED}${ERROR_SYMBOL}${NC} $tool ${RED}NOT FOUND - REQUIRED!${NC}"
            echo -e "${BG_RED}${WHITE} FATAL ${NC} $tool is required for this pipeline. Please install it."
            exit 1
        fi
    done
    
    echo -e "\n${BOLD}SRA Tools:${NC}"
    # Check SRA tools
    for tool in "${sra_tools[@]}"; do
        if command -v "$tool" >/dev/null 2>&1; then
            TOOLS_AVAILABLE["$tool"]=true
            echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} $tool ${GRAY}(available)${NC}"
        else
            TOOLS_AVAILABLE["$tool"]=false
            echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} $tool ${GRAY}(not found)${NC}"
        fi
    done
    
    echo -e "\n${BOLD}Alignment Tools:${NC}"
    # Check aligners (at least one required for fallback)
    local aligner_found=false
    for aligner in "${aligners[@]}"; do
        if command -v "$aligner" >/dev/null 2>&1; then
            TOOLS_AVAILABLE["$aligner"]=true
            echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} $aligner ${GRAY}(for alignment)${NC}"
            aligner_found=true
        else
            TOOLS_AVAILABLE["$aligner"]=false
            echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} $aligner ${GRAY}(not found)${NC}"
        fi
    done
    
    if [[ "$aligner_found" == false ]]; then
        if [[ "$ENABLE_ALIGNMENT_MODE" == "true" ]]; then
            echo -e "  ${RED}${ERROR_SYMBOL}${NC} ${RED}No aligner found but alignment mode is enabled!${NC}"
            echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} ${YELLOW}Disabling alignment mode automatically${NC}"
            ENABLE_ALIGNMENT_MODE="false"
            log_warning "No aligner available - disabling alignment mode"
        else
            echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} ${YELLOW}No aligner found (running in alignment-free mode)${NC}"
            log_warning "No aligner available - running in alignment-free mode"
        fi
    else
        if [[ "$ENABLE_ALIGNMENT_MODE" == "true" ]]; then
            echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} ${GREEN}ALIGNMENT PIPELINE ACTIVE (Default)${NC} with $(echo "${aligners[@]}" | tr ' ' '/')${NC}"
            echo -e "  ${CYAN}Preferred aligner:${NC} ${BOLD}$PREFERRED_ALIGNER${NC} ${GRAY}(optimized for mitochondrial sequences)${NC}"
            echo -e "  ${CYAN}Alignment mode:${NC} ${BOLD}$ALIGNMENT_MODE${NC} ${GRAY}(adaptive = best accuracy)${NC}"
            echo -e "  ${CYAN}Subspecies reference:${NC} ${BOLD}$SUBSPECIES_REF${NC} ${GRAY}(auto-detection enabled)${NC}"
            echo -e "  ${BLUE}${INFO_SYMBOL}${NC} ${BLUE}Pipeline will align reads to subspecies-specific references for maximum accuracy${NC}"
        fi
    fi
    
    echo ""
}

# Unified logging function
_log() {
    local level="$1" message="$2" index="${3:-}" 
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    local prefix="$([[ -n "$index" ]] && echo "${GRAY}[${index}]${NC} " || echo "")"
    
    case "$level" in
        "ERROR") echo -e "${prefix}${BRIGHT_RED}${ERROR_SYMBOL}${NC} ${RED}ERROR${NC} ${GRAY}[$timestamp]${NC} $message" | tee -a "$ERROR_LOG" ;;
        "SUCCESS") echo -e "${prefix}${BRIGHT_GREEN}${SUCCESS_SYMBOL}${NC} ${GREEN}SUCCESS${NC} ${GRAY}[$timestamp]${NC} $message" ;;
        "INFO") echo -e "${prefix}${BRIGHT_BLUE}${INFO_SYMBOL}${NC} ${BLUE}INFO${NC} ${GRAY}[$timestamp]${NC} $message" ;;
        "WARNING") echo -e "${prefix}${BRIGHT_YELLOW}${WARNING_SYMBOL}${NC} ${YELLOW}WARNING${NC} ${GRAY}[$timestamp]${NC} $message" ;;
    esac
}

# Specialized logging functions for backward compatibility
log_error() { 
    local srr="$1" step="$2" error_msg="$3" index="${4:-}"
    _log "ERROR" "${BOLD}$srr${NC} ${ARROW_SYMBOL} ${YELLOW}$step${NC}: $error_msg" "$index"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] ERROR [$index] $srr - $step: $error_msg" >> "$ERROR_LOG"
}

log_success() { 
    local srr="$1" step="$2" index="${3:-}"
    _log "SUCCESS" "${BOLD}$srr${NC} ${ARROW_SYMBOL} ${CYAN}$step${NC}" "$index"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] SUCCESS [$index] $srr - $step" >> "$SUCCESS_LOG"
}

log_info() { _log "INFO" "$1" "${2:-}"; }
log_warning() { _log "WARNING" "$1" "${2:-}"; }

# Initialize log files
echo "Processing started at $(date)" > "$ERROR_LOG"
echo "Processing started at $(date)" > "$SUCCESS_LOG"
if [[ "$ENABLE_ALIGNMENT_MODE" == "true" ]]; then
    echo "Using ALIGNMENT-BASED mitochondrial sequence extraction pipeline (DEFAULT):" >> "$SUCCESS_LOG"
    echo "  - Alignment mode: $ALIGNMENT_MODE (adaptive = sam-dump + realign, streaming = direct align)" >> "$SUCCESS_LOG"
    echo "  - Preferred aligner: $PREFERRED_ALIGNER (optimized for accuracy and subspecies detection)" >> "$SUCCESS_LOG"
    echo "  - Subspecies reference: $SUBSPECIES_REF (auto-detection for improved alignment)" >> "$SUCCESS_LOG"
    echo "  - Pipeline: fasterq-dump -> align to subspecies reference -> extract MT reads" >> "$SUCCESS_LOG"
    echo "  - Fallback: sam-dump --aligned-region + realignment if SRA alignments available" >> "$SUCCESS_LOG"
    echo "  - Output: High-quality aligned BAM files + variant-ready sequences" >> "$SUCCESS_LOG"
else
    echo "Using alignment-free mitochondrial sequence extraction pipeline (FALLBACK):" >> "$SUCCESS_LOG"
    echo "  - Try sam-dump --aligned-region if SRA alignments available (preserves original alignments)" >> "$SUCCESS_LOG"
    echo "  - Fallback to streaming fasterq-dump for FASTA extraction (no local cache)" >> "$SUCCESS_LOG"
    echo "  - Creates BAM files for pipeline compatibility, no VCF files (alignment-free)" >> "$SUCCESS_LOG"
fi
echo "  - Output: {SRR}_mito_sequences.fasta for all mitochondrial sequences" >> "$SUCCESS_LOG"
echo "  - AWS S3 optimization from: https://registry.opendata.aws/ncbi-sra/" >> "$SUCCESS_LOG"

# Check tool availability first
check_tool_availability

# Initial storage monitoring
monitor_storage_usage

# Parallel processing functions
check_parallel_availability() {
    if [[ "$ENABLE_PARALLEL" == "true" ]] && command -v parallel >/dev/null 2>&1; then
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} GNU parallel available - parallel processing enabled"
        echo -e "  ${CYAN}Parallel jobs:${NC} ${BOLD}$PARALLEL_JOBS${NC}"
        echo -e "  ${CYAN}Threads per job:${NC} ${BOLD}$THREADS_PER_JOB${NC}"
        return 0
    else
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} GNU parallel not available or disabled - using sequential processing"
        ENABLE_PARALLEL=false
        return 1
    fi
}

# Check parallel processing availability
check_parallel_availability

cleanup_failed_srr() {
    local srr="$1"
    echo "  Cleaning up partial files for $srr..."
    rm -f "$OUTDIR/bam/${srr}_mito.unsorted.bam"
    rm -f "$OUTDIR/bam/${srr}_mito.bam"
    rm -f "$OUTDIR/bam/${srr}_mito.bam.bai"
    rm -f "$OUTDIR/mito_fasta/${srr}_mito_sequences.fasta"
    # Clean up any SRA cache files that might have been created for this SRR
    rm -f "${SRA_CACHE_DIR}/${srr}"* 2>/dev/null || true
    rm -rf "./sra/${srr}"* 2>/dev/null || true
}

# Function to check if SRA alignments are available
check_sra_alignments() {
    local srr="$1"
    echo "  Checking if SRA alignments are available for $srr..."
    
    # Check if sam-dump is available
    local sam_dump_available="${TOOL_sam_dump_AVAILABLE:-false}"
    if [[ "$sam_dump_available" != "true" ]]; then
        echo "  sam-dump not available, assuming no SRA alignments"
        return 1
    fi
    
    # Check if sam-dump header extraction works (fast test)
    echo "  Testing sam-dump header extraction..."
    if timeout 10 sam-dump --header "$srr" 2>/dev/null | head -10 | grep -q "@SQ\|@HD"; then
        echo "  SRA alignments detected for $srr (sam-dump header works)"
        return 0
    fi

    return 0
}

# Function to extract MT reads using sam-dump (when alignments are available)
extract_mito_with_sam_dump() {
    local srr="$1"
    local region="$2"  # chrM or MT
    local job_index="${3:-}"  # Optional job index for parallel processing
    
    echo "  Attempting sam-dump extraction for region: $region (keeping original alignments)"
    
    # Check if sam-dump is available
    local sam_dump_available="${TOOL_sam_dump_AVAILABLE:-false}"
    if [[ "$sam_dump_available" != "true" ]]; then
        log_error "$srr" "sam-dump missing" "sam-dump command not found"
        return 1
    fi
    
    # Construct S3 path for AWS Open Data Registry access
    SRR_PREFIX="${srr:0:6}"
    S3_PATH="s3://sra-pub-run-odp/sra/$SRR_PREFIX/$srr"
    
    echo "  Using AWS S3 path: $S3_PATH"
    
    # Try S3 path first - keep original alignments without realigning
    if (sam-dump --aligned-region "$region" "$S3_PATH" | samtools view -b - > "$OUTDIR/bam/${srr}_mito.unsorted.bam") &
    then
        SAM_PID=$!
        if monitor_progress "$OUTDIR/bam/${srr}_mito.unsorted.bam" "$SAM_PID" "sam-dump extraction ($region)" "$job_index"; then
            local read_count
            if read_count=$(samtools view -c "$OUTDIR/bam/${srr}_mito.unsorted.bam" 2>/dev/null) && [[ "$read_count" -gt 0 ]]; then
                echo "  Successfully extracted $read_count reads with sam-dump ($region)"
                return 0
            fi
        fi
    fi
    
    # Fallback to direct SRR access
    echo "  Falling back to direct SRR access for $region..."
    if (sam-dump --aligned-region "$region" "$srr" | samtools view -b - > "$OUTDIR/bam/${srr}_mito.unsorted.bam") &
    then
        SAM_PID=$!
        if monitor_progress "$OUTDIR/bam/${srr}_mito.unsorted.bam" "$SAM_PID" "sam-dump extraction ($region, direct)" "$job_index"; then
            local read_count
            if read_count=$(samtools view -c "$OUTDIR/bam/${srr}_mito.unsorted.bam" 2>/dev/null) && [[ "$read_count" -gt 0 ]]; then
                echo "  Successfully extracted $read_count reads with sam-dump ($region, direct)"
                return 0
            fi
        fi
    fi
    
    return 1
}

# Function to extract MT reads using minimap2 streaming alignment
extract_mito_with_minimap2_streaming() {
    local srr="$1"
    local job_index="${2:-}"  # Optional job index for parallel processing
    local subspecies_ref=$(select_subspecies_reference "$srr")
    
    echo "  Using minimap2 streaming alignment (no index required)..."
    echo "  Reference: $(basename "$subspecies_ref")"
    
    # Check if minimap2 is available
    local minimap2_available="${TOOL_minimap2_AVAILABLE:-false}"
    if [[ "$minimap2_available" != "true" ]]; then
        log_error "$srr" "minimap2 missing" "minimap2 command not found"
        return 1
    fi
    
    # Check if subspecies reference exists
    if [[ ! -f "$subspecies_ref" ]]; then
        echo "  Warning: Subspecies reference not found: $subspecies_ref"
        echo "  Falling back to default reference: $REF"
        subspecies_ref="$REF"
    fi
    
    # Use mounted volume directories for fasterq-dump operations
    local fq_tmp="${FASTERQ_TEMP_DIR}/${srr}_$$"
    mkdir -p "$fq_tmp"
    
    # Stream FASTQ -> Align -> Filter MT reads -> BAM
    local mt_region=$(get_mt_region_name "$subspecies_ref")
    echo "  Extracting reads aligned to region: $mt_region"
    
    # Streaming pipeline: fasterq-dump -> minimap2 -> filter MT -> BAM
    if (fasterq-dump --stdout --no-cache -t "$fq_tmp" "$srr" 2>/dev/null | \
        minimap2 -ax sr -t "$THREADS" "$subspecies_ref" - 2>/dev/null | \
        samtools view -b -h -F 4 - | \
        samtools view -b -h - "$mt_region" > "$OUTDIR/bam/${srr}_mito.unsorted.bam") 2>/dev/null; then
        
        # Clean up process-specific temp directory
        rm -rf "$fq_tmp" 2>/dev/null || true
        
        # Check if we got any reads
        local read_count
        if read_count=$(samtools view -c "$OUTDIR/bam/${srr}_mito.unsorted.bam" 2>/dev/null) && [[ "$read_count" -gt 0 ]]; then
            echo "  Successfully extracted $read_count aligned mitochondrial reads"
            return 0
        else
            log_error "$srr" "no MT reads" "No mitochondrial reads found after alignment"
            return 1
        fi
    else
        # Clean up on failure
        rm -rf "$fq_tmp" 2>/dev/null || true
        log_error "$srr" "streaming alignment" "Failed to stream and align reads"
        return 1
    fi
}

# Function to extract MT reads using adaptive streaming (sam-dump + realignment fallback)
extract_mito_adaptive_streaming() {
    local srr="$1"
    local job_index="${2:-}"  # Optional job index for parallel processing
    local subspecies_ref=$(select_subspecies_reference "$srr")
    
    echo "  Using adaptive streaming: trying sam-dump + realignment first..."
    
    # Try sam-dump first (fastest if alignments exist)
    if check_sra_alignments "$srr"; then
        echo "  Attempting to extract existing alignments and realign to subspecies reference..."
        
        # Extract existing alignments and realign to subspecies reference
        local mt_region=$(get_mt_region_name "$subspecies_ref")
        echo "  Target mitochondrial region: $mt_region"
        
        for region in "chrM" "MT"; do
            echo "  Trying sam-dump for region: $region"
            
            if (sam-dump --aligned-region "$region" "$srr" 2>/dev/null | \
                samtools fastq - 2>/dev/null | \
                minimap2 -ax sr -t "$THREADS" "$subspecies_ref" - 2>/dev/null | \
                samtools view -b -h -F 4 - | \
                samtools view -b -h - "$mt_region" > "$OUTDIR/bam/${srr}_mito.unsorted.bam") 2>/dev/null; then
                
                local read_count
                if read_count=$(samtools view -c "$OUTDIR/bam/${srr}_mito.unsorted.bam" 2>/dev/null) && [[ "$read_count" -gt 0 ]]; then
                    echo "  Successfully extracted $read_count reads via sam-dump + realignment ($region)"
                    return 0
                fi
            fi
        done
    fi
    
    # Fallback to streaming alignment
    echo "  Falling back to direct streaming alignment..."
    extract_mito_with_minimap2_streaming "$srr" "$job_index"
}

# Function to extract MT sequences using streaming fasterq-dump (original alignment-free version)
extract_mito_original_fastq() {
    local srr="$1"
    local job_index="${2:-}"  # Optional job index for parallel processing
    
    echo "  Using streaming fasterq-dump approach to extract FASTA sequences (no alignment)..."
    
    # Check required tools
    local fasterq_dump_available="${TOOL_fasterq_dump_AVAILABLE:-false}"
    if [[ "$fasterq_dump_available" != "true" ]]; then
        log_error "$srr" "fasterq-dump missing" "fasterq-dump command not found"
        return 1
    fi
    
    # Use optimized fasterq-dump with explicit temp and output directories on mounted volume
    echo "  Streaming FASTQ to FASTA conversion using mounted volume for temp files..."
    
    # Use mounted volume directories for all fasterq-dump operations
    local fq_tmp="${FASTERQ_TEMP_DIR}/${srr}_$$"
    local fq_out="$FASTERQ_OUTPUT_DIR"
    mkdir -p "$fq_tmp" "$fq_out"
    
    # Try to detect if data is paired-end by checking metadata first
    local is_paired=false
    local sra_stat_available="${TOOL_sra_stat_AVAILABLE:-false}"
    if [[ "$sra_stat_available" == "true" ]]; then
        local stat_output
        if stat_output=$(sra-stat --quick "$srr" 2>/dev/null); then
            if echo "$stat_output" | grep -q "nreads.*2\|spots.*paired"; then
                is_paired=true
                echo "  Detected paired-end data from metadata"
            else
                echo "  Detected single-end data from metadata"
            fi
        else
            echo "  Could not determine read structure from metadata, will try paired-end first"
            is_paired=true  # Default to trying paired-end first
        fi
    else
        echo "  sra-stat not available, will try paired-end first"
        is_paired=true
    fi
    
    # Create FASTA output directly from FASTQ with consistent naming
    local extraction_success=false
    local mito_fasta="$OUTDIR/mito_fasta/${srr}.fasta"
    
    if [[ "$is_paired" == true ]]; then
        echo "  Attempting paired-end FASTQ to FASTA conversion (temp dir: $fq_tmp)..."
        # Try paired-end with split files using explicit temp and output directories
        if (fasterq-dump --stdout --no-cache --split-3 -t "$fq_tmp" -O "$fq_out" "$srr" 2>/dev/null | \
            awk 'NR%4==1{printf ">%s\n", substr($0,2)} NR%4==2{print $0}' > "$mito_fasta") 2>/dev/null; then
            extraction_success=true
            echo "  Paired-end FASTQ to FASTA conversion successful"
        fi
    fi
    
    # If paired-end failed or we detected single-end, try single-end
    if [[ "$extraction_success" == false ]]; then
        echo "  Attempting single-end FASTQ to FASTA conversion (temp dir: $fq_tmp)..."
        if (fasterq-dump --stdout --no-cache -t "$fq_tmp" -O "$fq_out" "$srr" 2>/dev/null | \
            awk 'NR%4==1{printf ">%s\n", substr($0,2)} NR%4==2{print $0}' > "$mito_fasta") 2>/dev/null; then
            extraction_success=true
            echo "  Single-end FASTQ to FASTA conversion successful"
        fi
    fi
    
    # Clean up process-specific temp directory after extraction
    rm -rf "$fq_tmp" 2>/dev/null || true
    
    if [[ "$extraction_success" == false ]]; then
        log_error "$srr" "FASTQ extraction" "Failed to extract FASTQ sequences"
        return 1
    fi
    
    # Check if we got any sequences
    local seq_count
    if [[ -f "$mito_fasta" ]] && seq_count=$(grep -c "^>" "$mito_fasta" 2>/dev/null) && [[ "$seq_count" -gt 0 ]]; then
        echo "  Successfully extracted $seq_count sequences to $mito_fasta"
        
        # Create a dummy BAM file for compatibility with downstream processing
        # We'll create an unaligned BAM file with the sequence names
        echo "  Creating dummy BAM file for pipeline compatibility..."
        if [[ -f "$REF" ]]; then
            samtools view -H "$REF" > "$OUTDIR/bam/${srr}_header.sam" 2>/dev/null || {
                # Create minimal SAM header if reference header fails
                echo -e "@HD\tVN:1.6\tSO:unsorted" > "$OUTDIR/bam/${srr}_header.sam"
                echo -e "@SQ\tSN:chrM\tLN:16299" >> "$OUTDIR/bam/${srr}_header.sam"
            }
        else
            # Create minimal SAM header when reference is not available
            echo -e "@HD\tVN:1.6\tSO:unsorted" > "$OUTDIR/bam/${srr}_header.sam"
            echo -e "@SQ\tSN:chrM\tLN:16299" >> "$OUTDIR/bam/${srr}_header.sam"
        fi
        
        # Convert FASTA sequences to unaligned SAM records, then to BAM
        awk '/>/{if(seq) print name"\t4\t*\t0\t0\t*\t*\t0\t0\t"seq"\t*"; name=substr($0,2); seq=""} !/^>/{seq=seq$0} END{if(seq) print name"\t4\t*\t0\t0\t*\t*\t0\t0\t"seq"\t*"}' "$mito_fasta" | \
        cat "$OUTDIR/bam/${srr}_header.sam" - | \
        samtools view -b - > "$OUTDIR/bam/${srr}_mito.unsorted.bam" 2>/dev/null
        
        # Clean up temporary files
        rm -f "$OUTDIR/bam/${srr}_header.sam"
        
        return 0
    else
        log_error "$srr" "FASTA extraction result" "No sequences extracted"
        return 1
    fi
}

# Main function to extract MT sequences - supports both alignment and alignment-free modes
extract_mito_with_fastq() {
    local srr="$1"
    local job_index="${2:-}"  # Optional job index for parallel processing
    
    if [[ "$ENABLE_ALIGNMENT_MODE" == "true" ]]; then
        echo "  ${BLUE}${GEAR_SYMBOL}${NC} ALIGNMENT PIPELINE: Using subspecies-specific reference alignment for optimal results"
        
        case "$ALIGNMENT_MODE" in
            "streaming") 
                if [[ "$PREFERRED_ALIGNER" == "minimap2" ]]; then
                    extract_mito_with_minimap2_streaming "$srr" "$job_index"
                else
                    log_error "$srr" "aligner not supported" "Only minimap2 is currently supported for streaming alignment"
                    return 1
                fi
                ;;
            "adaptive") 
                extract_mito_adaptive_streaming "$srr" "$job_index"
                ;;
            *) 
                log_warning "Unknown alignment mode: $ALIGNMENT_MODE, falling back to streaming"
                extract_mito_with_minimap2_streaming "$srr" "$job_index"
                ;;
        esac
    else
        echo "  ${YELLOW}${WARNING_SYMBOL}${NC} FALLBACK MODE: Alignment disabled - extracting sequences directly (reduced accuracy)"
        extract_mito_original_fastq "$srr" "$job_index"
    fi
}

# Safe command execution with error handling
safe_execute() {
    local description="$1"
    shift
    echo -e "  ${PROCESSING_SYMBOL} ${description}..."
    if "$@"; then
        echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} ${description} completed"
        return 0
    else
        local exit_code=$?
        echo -e "  ${RED}${ERROR_SYMBOL}${NC} FAILED: ${description} (exit code: ${BOLD}$exit_code${NC})"
        return $exit_code
    fi
}

# Index reference once (with error handling) - only if reference file exists
if [[ -f "$REF" ]]; then
    if ! safe_execute "Indexing reference genome" samtools faidx "$REF"; then
        echo "WARNING: Could not index reference genome, but continuing in alignment-free mode"
    else
        # Create a copy of reference with chrM name for alignment compatibility
        if ! sed 's/>NC_005089.1/>chrM/' "$REF" > "$OUTDIR/reference_chrM.fasta"; then
            echo "WARNING: Could not create chrM reference, but continuing in alignment-free mode"
        else
            if ! safe_execute "Indexing chrM reference" samtools faidx "$OUTDIR/reference_chrM.fasta"; then
                echo "WARNING: Could not index chrM reference, but continuing in alignment-free mode"
            fi
        fi
    fi
else
    echo "WARNING: Reference file not found at $REF - will use alignment-free fallback mode"
    echo "FALLBACK MODE: Skipping reference indexing (file not available)"
fi

# Note: For alignment mode, we use streaming alignment (no index creation needed)
if [[ "$ENABLE_ALIGNMENT_MODE" == "true" ]]; then
    echo "ALIGNMENT PIPELINE: Using streaming alignment (no index pre-creation needed)"
else
    echo "FALLBACK MODE: Skipping aligner operations (alignment disabled)"
fi

# Function to ask user permission for processing non-aligned SRRs
ask_user_permission() {
    local nonaligned_count="$1"
    echo ""
    echo "=================================================="
    echo "NON-ALIGNED SRRs DETECTED"
    echo "=================================================="
    echo "Found $nonaligned_count SRR entries without alignment data."
    echo "These will require using fasterq-dump to download and align reads,"
    echo "which is slower and requires more bandwidth."
    echo ""
    echo "Non-aligned SRRs list has been saved to: $OUTDIR/nonaligned_srrs.txt"
    echo ""
    echo "Would you like to process these non-aligned SRRs now? (y/N)"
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

# Common post-processing function for BAM sorting, minimal VCF creation, and consensus building (alignment-free mode)
process_bam_to_consensus() {
    local SRR="$1"
    local READ_COUNT="$2"
    local SRR_SUCCESS=true
    
    # 2. Sort BAM file with explicit temporary directory
    local sort_tmpdir="$TMPDIR/samtools/${SRR}_sort"
    mkdir -p "$sort_tmpdir"
    if ! safe_execute "Sorting BAM file" samtools sort -T "$sort_tmpdir/${SRR}_sort_tmp" -o "$OUTDIR/bam/${SRR}_mito.bam" "$OUTDIR/bam/${SRR}_mito.unsorted.bam"; then
        log_error "$SRR" "sort BAM" "Failed to sort BAM file"
        SRR_SUCCESS=false
    else
        rm -f "$OUTDIR/bam/${SRR}_mito.unsorted.bam"
        # Clean up sort temporary directory
        rm -rf "$sort_tmpdir"
        
        if ! safe_execute "Indexing BAM file" samtools index "$OUTDIR/bam/${SRR}_mito.bam"; then
            log_error "$SRR" "index BAM" "Failed to index BAM file"
            SRR_SUCCESS=false
        else
            echo "  Final BAM contains $READ_COUNT reads/sequences"
        fi
    fi

    # Skip VCF creation if BAM processing failed
    if [[ "$SRR_SUCCESS" == false ]]; then
        echo "  WARNING: Skipping $SRR due to BAM processing failure"
        cleanup_failed_srr "$SRR"
        FAILED_SRRS+=("$SRR")
        ((FAILED++))
        return 1
    fi

    # 3. VCF creation depends on alignment mode
    if [[ "$ENABLE_ALIGNMENT_MODE" == "true" ]]; then
        echo "  Skipping VCF creation in this version (aligned sequences ready for variant calling)"
    else
        echo "  Skipping VCF creation (alignment-free fallback mode - no variants called)"
    fi

    # 4. Extract mitochondrial sequences using consistent naming
    local mito_sequences_file="$OUTDIR/mito_fasta/${SRR}_mito_sequences.fasta"
    local extracted_fasta="$OUTDIR/mito_fasta/${SRR}_mito_sequences.fasta"
    
    if [[ -f "$extracted_fasta" ]]; then
        if [[ "$ENABLE_ALIGNMENT_MODE" == "true" ]]; then
            echo "  Using extracted mitochondrial sequences (alignment pipeline)"
        else
            echo "  Using extracted mitochondrial sequences (alignment-free fallback mode)"
        fi
        local seq_count=$(grep -c "^>" "$extracted_fasta" 2>/dev/null || echo "0")
        echo "  Found $seq_count mitochondrial sequences in $extracted_fasta"
    else
        # For sam-dump extracted data, convert BAM to FASTA sequences with consistent naming
        echo "  Converting BAM to mitochondrial sequences..."
        if ! safe_execute "Converting BAM to FASTA sequences" \
            sh -c "samtools fasta '$OUTDIR/bam/${SRR}_mito.bam' | sed 's/^>/>${SRR}_/' > '$mito_sequences_file'"; then
            log_error "$SRR" "BAM to FASTA conversion" "Failed to convert BAM to FASTA"
            SRR_SUCCESS=false
        else
            local seq_count=$(grep -c "^>" "$mito_sequences_file" 2>/dev/null || echo "0")
            echo "  Converted $seq_count sequences from BAM to $mito_sequences_file"
        fi
    fi

    # Final status for this SRR
    if [[ "$SRR_SUCCESS" == true ]]; then
        if [[ "$ENABLE_ALIGNMENT_MODE" == "true" ]]; then
            echo ">>> Successfully completed $SRR (alignment pipeline)"
        else
            echo ">>> Successfully completed $SRR (alignment-free fallback mode)"
        fi
        if [[ "$ENABLE_ALIGNMENT_MODE" == "true" ]]; then
            log_success "$SRR" "complete alignment pipeline"
        else
            log_success "$SRR" "complete pipeline (alignment-free fallback)"
        fi
        SUCCESSFUL_SRRS+=("$SRR")
        ((SUCCESSFUL++))
        return 0
    else
        echo ">>> Failed to complete $SRR"
        cleanup_failed_srr "$SRR"
        FAILED_SRRS+=("$SRR")
        ((FAILED++))
        return 1
    fi
}

# Function to process a single SRR with known alignment status (aligned)
process_aligned_srr() {
    local SRR="$1"
    local INDEX="${2:-}"
    local SRR_SUCCESS=true
    local READ_COUNT=0
    
    echo -e "  ${PROCESSING_SYMBOL} ${CYAN}Extracting & aligning mitochondrial reads${NC} using ${BOLD}sam-dump + alignment${NC} approach..."
    echo -e "  ${BLUE}${INFO_SYMBOL}${NC} Alignment pipeline: Extracting reads → Aligning to subspecies reference → Quality filtering"
    echo -e "  ${YELLOW}${INFO_SYMBOL}${NC} This may take several minutes for large datasets (alignment adds accuracy)..."
    
    # Try chrM region first, then MT region if chrM fails
    if extract_mito_with_sam_dump "$SRR" "chrM" "$INDEX"; then
        READ_COUNT=$(samtools view -c "$OUTDIR/bam/${SRR}_mito.unsorted.bam" 2>/dev/null || echo "0")
        log_success "$SRR" "sam-dump chrM extraction" "$INDEX"
    elif extract_mito_with_sam_dump "$SRR" "MT" "$INDEX"; then
        READ_COUNT=$(samtools view -c "$OUTDIR/bam/${SRR}_mito.unsorted.bam" 2>/dev/null || echo "0")
        log_success "$SRR" "sam-dump MT extraction" "$INDEX"
    else
        echo "  sam-dump failed for both chrM and MT regions"
        log_error "$SRR" "sam-dump + alignment" "Failed to extract reads with sam-dump, falling back to streaming alignment approach" "$INDEX"
        
        # Fallback to streaming alignment approach  
        if extract_mito_with_fastq "$SRR" "$INDEX"; then
            READ_COUNT=$(samtools view -c "$OUTDIR/bam/${SRR}_mito.unsorted.bam" 2>/dev/null || echo "0")
            log_success "$SRR" "streaming alignment pipeline (fallback)" "$INDEX"
        else
            log_error "$SRR" "alignment pipeline" "Both sam-dump+alignment and streaming alignment approaches failed" "$INDEX"
            SRR_SUCCESS=false
        fi
    fi
    
    # Check if we got any reads
    if [[ "$SRR_SUCCESS" == false ]] || [[ "${READ_COUNT:-0}" -eq 0 ]]; then
        if [[ "${READ_COUNT:-0}" -eq 0 ]]; then
            log_error "$SRR" "no reads" "No mitochondrial reads found after trying all approaches" "$INDEX"
        fi
        echo -e "  ${YELLOW}${WARNING_SYMBOL} WARNING:${NC} Skipping $SRR due to extraction failure or no mitochondrial reads"
        cleanup_failed_srr "$SRR"
        FAILED_SRRS+=("$SRR")
        ((FAILED++))
        return 1
    fi
    
    echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} Successfully extracted ${BOLD}$READ_COUNT${NC} mitochondrial reads"
    
    # Use common post-processing function for alignment-free mode
    process_bam_to_consensus "$SRR" "$READ_COUNT"
}

# Function to process a single SRR with known alignment status (non-aligned)
process_nonaligned_srr() {
    local SRR="$1"
    local INDEX="${2:-}"
    local SRR_SUCCESS=true
    local READ_COUNT=0
    
    echo "  ${PROCESSING_SYMBOL} ${CYAN}Extracting & aligning mitochondrial reads${NC} using streaming alignment pipeline..."
    echo "  ${BLUE}${INFO_SYMBOL}${NC} Alignment pipeline: Streaming FASTQ → Real-time alignment → Mitochondrial filtering"
    echo "  ${YELLOW}${INFO_SYMBOL}${NC} This may take several minutes for large datasets (alignment ensures accuracy)..."
    
    if extract_mito_with_fastq "$SRR" "$INDEX"; then
        READ_COUNT=$(samtools view -c "$OUTDIR/bam/${SRR}_mito.unsorted.bam" 2>/dev/null || echo "0")
        log_success "$SRR" "streaming alignment pipeline" "$INDEX"
    else
        log_error "$SRR" "streaming alignment pipeline" "Failed to stream, align, and extract mitochondrial reads" "$INDEX"
        SRR_SUCCESS=false
    fi
    
    # Check if we got any reads
    if [[ "$SRR_SUCCESS" == false ]] || [[ "${READ_COUNT:-0}" -eq 0 ]]; then
        if [[ "${READ_COUNT:-0}" -eq 0 ]]; then
            log_error "$SRR" "no reads" "No mitochondrial reads found" "$INDEX"
        fi
        echo "  WARNING: Skipping $SRR due to extraction failure or no mitochondrial reads"
        cleanup_failed_srr "$SRR"
        FAILED_SRRS+=("$SRR")
        ((FAILED++))
        return 1
    fi
    
    echo "  Successfully extracted $READ_COUNT mitochondrial reads"
    
    # Use common post-processing function for alignment-free mode
    process_bam_to_consensus "$SRR" "$READ_COUNT"
}

# Helper functions for monitoring
_get_file_size() {
    local file="$1"
    if [[ -f "$file" ]]; then
        # Linux stat command (prefer this for consistency)
        stat -c%s "$file" 2>/dev/null || stat -f%z "$file" 2>/dev/null || echo "0"
    else
        echo "0"
    fi
}

_get_human_size() {
    local file="$1"
    if [[ -f "$file" ]]; then
        ls -lh "$file" 2>/dev/null | awk '{print $5}' || echo "0"
    else
        echo "0"
    fi
}

_update_parallel_status() {
    local file="$1" human_size="$2" current_time="$3" last_status_update="$4"
    # Update every 10 seconds for balanced performance and visibility
    if [[ $((current_time - last_status_update)) -ge 10 ]]; then
        update_job_status "CURRENT_FILE" "$(basename "$file")"
        update_job_status "CURRENT_SIZE" "$human_size"
        echo "$current_time"
    else
        echo "$last_status_update"
    fi
}

_update_sequential_display() {
    local human_size="$1" stall_count="$2" stall_seconds="$3"
    if [[ "$stall_count" -gt $((60 / PROGRESS_UPDATE_INTERVAL)) ]]; then
        printf "\r${CLEAR_LINE}  ${BLUE}Progress:${NC} ${YELLOW}%s${NC} ${YELLOW}⚠${NC} (stalled %ds)" "$human_size" "$stall_seconds"
    else
        printf "\r${CLEAR_LINE}  ${BLUE}Progress:${NC} ${GREEN}%s${NC} ${GREEN}✓${NC} (growing)" "$human_size"
    fi
}

_finalize_monitoring() {
    local file="$1" process_exit_code="$2" progress_prefix="$3" progress_log="$4" has_job_status_file="$5"
    local final_size=$(_get_human_size "$file")
    
    # Log final status
    if [[ -f "$file" ]]; then
        local status=$([ "$process_exit_code" -eq 0 ] && echo "Complete: $final_size ✓" || echo "Failed: $final_size ✗")
        echo "[$(date '+%H:%M:%S')] ${progress_prefix}$status" >> "$progress_log"
        
        # Terminal update for sequential mode
        if [[ "$has_job_status_file" == false && "$USE_COLORS" == "true" ]]; then
            local symbol=$([ "$process_exit_code" -eq 0 ] && echo "${GREEN}✓${NC}" || echo "${RED}✗${NC}")
            printf "\r${CLEAR_LINE}  ${BLUE}Progress:${NC} %s %s\n" "$final_size" "$symbol"
        fi
    else
        echo "[$(date '+%H:%M:%S')] ${progress_prefix}Failed: No output file created ✗" >> "$progress_log"
        [[ "$has_job_status_file" == false && "$USE_COLORS" == "true" ]] && 
            printf "\r${CLEAR_LINE}  ${BLUE}Progress:${NC} ${RED}No output file${NC} ${RED}✗${NC}\n"
    fi
    
    # Copy log and cleanup
    [[ -n "${JOB_LOG:-}" ]] && cat "$progress_log" >> "$JOB_LOG" 2>/dev/null || true
    rm -f "$progress_log" 2>/dev/null || true
}

# Function to monitor file growth with unified progress tracking
monitor_progress() {
    local file="$1" pid="$2" description="$3" srr_index="${4:-}"
    local progress_prefix="$([[ -n "$srr_index" ]] && echo "${GRAY}[Job ${srr_index}]${NC} " || echo "")"
    local progress_log="${TMPDIR}/progress_${pid}_${RANDOM}.log"
    local has_job_status_file=false
    
    # Check if we're in parallel context
    [[ -n "${JOB_STATUS_FILE:-}" && -f "${JOB_STATUS_FILE:-}" ]] && has_job_status_file=true
    
    # Initialize monitoring
    echo "[$(date '+%H:%M:%S')] ${progress_prefix}Starting monitoring: $description" >> "$progress_log"
    echo "[DEBUG] monitor_progress: file=$file, pid=$pid, has_job_status_file=$has_job_status_file" >> "$progress_log"
    echo "[DEBUG] monitor_progress: JOB_STATUS_FILE=${JOB_STATUS_FILE:-unset}" >> "$progress_log"
    
    if [[ "$has_job_status_file" == true ]]; then
        echo "[INFO] monitor_progress: Using parallel mode with job status file" >> "$progress_log"
    else
        echo "[INFO] monitor_progress: Using sequential mode with terminal display" >> "$progress_log"
        echo -e "  ${progress_prefix}${BLUE}${GEAR_SYMBOL}${NC} Monitoring progress for: ${CYAN}$description${NC}"
        [[ "$USE_COLORS" == "true" ]] && printf "  ${BLUE}Progress:${NC} Waiting for file... " || printf "  Progress: Waiting for file... "
    fi
    
    # Main monitoring loop
    local last_size=0 stall_count=0 last_update=0 last_status_update=0
    local start_time=$(date +%s)
    
    while kill -0 "$pid" 2>/dev/null; do
        local current_time=$(date +%s)
        
        if [[ -f "$file" ]]; then
            local current_size=$(_get_file_size "$file")
            local human_size=$(_get_human_size "$file")
            
            # Debug logging for first few iterations
            if [[ $((current_time - start_time)) -le 30 ]]; then
                echo "[DEBUG] monitor_progress: file exists, current_size=$current_size, human_size=$human_size, last_size=$last_size" >> "$progress_log"
            fi
            
            # Update job status for parallel mode
            [[ "$has_job_status_file" == true ]] && last_status_update=$(_update_parallel_status "$file" "$human_size" "$current_time" "$last_status_update")
            
            if [[ "$current_size" -gt "$last_size" ]]; then
                # Log progress changes every 10 seconds for balanced logging frequency
                if [[ $((current_time - last_update)) -ge 10 ]]; then
                    echo "[$(date '+%H:%M:%S')] ${progress_prefix}Progress: $human_size (growing)" >> "$progress_log"
                    last_update=$current_time
                fi
                # Update terminal for sequential mode
                [[ "$has_job_status_file" == false && "$USE_COLORS" == "true" ]] && _update_sequential_display "$human_size" 0 0
                last_size="$current_size"
                stall_count=0
            else
                ((stall_count++))
                local stall_seconds=$((stall_count * PROGRESS_UPDATE_INTERVAL))
                # Log stall warnings
                [[ "$stall_count" -gt $((60 / PROGRESS_UPDATE_INTERVAL)) && $((stall_seconds % 60)) -eq 0 ]] && 
                    echo "[$(date '+%H:%M:%S')] ${progress_prefix}Warning: Stalled for ${stall_seconds}s at $human_size" >> "$progress_log"
                # Update terminal for sequential mode
                [[ "$has_job_status_file" == false && "$USE_COLORS" == "true" ]] && _update_sequential_display "$human_size" "$stall_count" "$stall_seconds"
            fi
        else
            # File not created yet
            if [[ $((current_time - start_time)) -le 30 ]]; then
                echo "[DEBUG] monitor_progress: file does not exist yet: $file" >> "$progress_log"
            fi
            [[ "$has_job_status_file" == true ]] && { update_job_status "CURRENT_FILE" "waiting..."; update_job_status "CURRENT_SIZE" "0"; }
            [[ "$has_job_status_file" == false && "$USE_COLORS" == "true" ]] && printf "\r${CLEAR_LINE}  ${BLUE}Progress:${NC} ${YELLOW}Waiting for file...${NC} ${YELLOW}●${NC}"
        fi
        sleep "$PROGRESS_UPDATE_INTERVAL"
    done
    
    # Wait for process completion and finalize
    wait "$pid"
    local process_exit_code=$?
    _finalize_monitoring "$file" "$process_exit_code" "$progress_prefix" "$progress_log" "$has_job_status_file"
    return $process_exit_code
}


# Thread-safe counter increment function
atomic_increment() {
    local counter_name="$1"
    local increment="${2:-1}"
    
    # Use file-based locking for thread safety
    local lock_file="$TMPDIR/.${counter_name}_lock"
    local counter_file="$TMPDIR/.${counter_name}_counter"
    
    # Create lock file and wait if locked
    while ! (set -C; echo $$ > "$lock_file") 2>/dev/null; do
        sleep 0.1
    done
    
    # Read current value, increment, and write back
    local current_value=$(cat "$counter_file" 2>/dev/null || echo "0")
    local new_value=$((current_value + increment))
    echo "$new_value" > "$counter_file"
    
    # Release lock
    rm -f "$lock_file"
    
    echo "$new_value"
}

# Thread-safe array append function
atomic_append() {
    local array_name="$1"
    local value="$2"
    local array_file="$TMPDIR/.${array_name}_array"
    
    # Use file-based locking
    local lock_file="$TMPDIR/.${array_name}_lock"
    
    while ! (set -C; echo $$ > "$lock_file") 2>/dev/null; do
        sleep 0.1
    done
    
    echo "$value" >> "$array_file"
    rm -f "$lock_file"
}

# Function to update job status with current file information
update_job_status() {
    local key="$1"
    local value="$2"
    
    # Only update if we have a job status file
    if [[ -n "${JOB_STATUS_FILE:-}" ]] && [[ -f "$JOB_STATUS_FILE" ]]; then
        # Use sed to update the specific key
        if grep -q "^${key}=" "$JOB_STATUS_FILE"; then
            sed -i "s|^${key}=.*|${key}=${value}|" "$JOB_STATUS_FILE"
        else
            echo "${key}=${value}" >> "$JOB_STATUS_FILE"
        fi
        # Debug logging for CURRENT_SIZE updates
        if [[ "$key" == "CURRENT_SIZE" && -n "${JOB_LOG:-}" ]]; then
            echo "[DEBUG] update_job_status: Updated $key=$value in $JOB_STATUS_FILE" >> "${JOB_LOG}"
        fi
    else
        # Debug logging when job status file is not available
        if [[ "$key" == "CURRENT_SIZE" && -n "${JOB_LOG:-}" ]]; then
            echo "[DEBUG] update_job_status: Cannot update $key=$value - JOB_STATUS_FILE=${JOB_STATUS_FILE:-unset}" >> "${JOB_LOG}"
        fi
    fi
}

# Function to process a single SRR in parallel context
process_srr_parallel() {
    local srr="$1"
    local srr_type="$2"  # "aligned" or "nonaligned"
    local job_id="$3"
    
    # Set up job-specific environment (preserve original TMPDIR)
    local original_tmpdir="$TMPDIR"
    local job_tmpdir="$TMPDIR/job_${job_id}"
    mkdir -p "$job_tmpdir"
    
    # Use job-specific temp for this process only
    export TMPDIR="$job_tmpdir"
    export TMP="$job_tmpdir"
    export TEMP="$job_tmpdir"
    
    # Set up job-specific logs and status files
    local job_error_log="$TMPDIR/job_${job_id}_error.log"
    local job_success_log="$TMPDIR/job_${job_id}_success.log"
    local job_status_file="$original_tmpdir/job_${job_id}_status.txt"
    export JOB_LOG="$job_success_log"  # For monitor_progress to use
    export JOB_STATUS_FILE="$job_status_file"  # For tracking current file/status
    
    # Initialize job status file
    echo "JOB_ID=$job_id" > "$job_status_file"
    echo "SRR=$srr" >> "$job_status_file"
    echo "TYPE=$srr_type" >> "$job_status_file"
    echo "STATUS=starting" >> "$job_status_file"
    echo "START_TIME=$(date '+%Y-%m-%d %H:%M:%S')" >> "$job_status_file"
    echo "CURRENT_FILE=" >> "$job_status_file"
    echo "CURRENT_SIZE=" >> "$job_status_file"
    echo "STEP=" >> "$job_status_file"
    
    echo "[JOB $job_id] Processing $srr ($srr_type) at $(date)" | tee -a "$job_error_log"
    
    local success=false
    local read_count=0
    
    # Process based on type
    if [[ "$srr_type" == "aligned" ]]; then
        # Update status before processing
        sed -i "s/STATUS=.*/STATUS=processing/" "$job_status_file"
        sed -i "s/STEP=.*/STEP=sam-dump + alignment/" "$job_status_file"
        
        if process_aligned_srr "$srr" "$job_id"; then
            success=true
            read_count=$(samtools view -c "$OUTDIR/bam/${srr}_mito.bam" 2>/dev/null || echo "0")
            # Update final status
            sed -i "s/STATUS=.*/STATUS=completed/" "$job_status_file"
            sed -i "s/STEP=.*/STEP=finished/" "$job_status_file"
        else
            sed -i "s/STATUS=.*/STATUS=failed/" "$job_status_file"
        fi
    else
        # Update status before processing
        sed -i "s/STATUS=.*/STATUS=processing/" "$job_status_file"
        sed -i "s/STEP=.*/STEP=fasterq-dump + alignment/" "$job_status_file"
        
        if process_nonaligned_srr "$srr" "$job_id"; then
            success=true
            read_count=$(samtools view -c "$OUTDIR/bam/${srr}_mito.bam" 2>/dev/null || echo "0")
            # Update final status
            sed -i "s/STATUS=.*/STATUS=completed/" "$job_status_file"
            sed -i "s/STEP=.*/STEP=finished/" "$job_status_file"
        else
            sed -i "s/STATUS=.*/STATUS=failed/" "$job_status_file"
        fi
    fi
    
    # Update counters atomically
    if [[ "$success" == true ]]; then
        atomic_increment "successful" 1
        atomic_append "successful_srrs" "$srr"
        echo "[JOB $job_id] SUCCESS: $srr completed with $read_count reads" | tee -a "$job_success_log"
    else
        atomic_increment "failed" 1
        atomic_append "failed_srrs" "$srr"
        echo "[JOB $job_id] FAILED: $srr" | tee -a "$job_error_log"
    fi
    
    atomic_increment "processed" 1
    
    # Restore original environment
    export TMPDIR="$original_tmpdir"
    export TMP="$original_tmpdir"
    export TEMP="$original_tmpdir"
    
    # Clean up job-specific temp directory but keep status file for monitoring
    rm -rf "$job_tmpdir"
    
    # Mark completion time in status file
    echo "END_TIME=$(date '+%Y-%m-%d %H:%M:%S')" >> "$job_status_file"
    
    return $([[ "$success" == true ]] && echo 0 || echo 1)
}

# Export functions for parallel processing
export -f process_srr_parallel
export -f process_aligned_srr
export -f process_nonaligned_srr
export -f extract_mito_with_sam_dump
export -f extract_mito_with_fastq
export -f extract_mito_original_fastq
export -f extract_mito_with_minimap2_streaming
export -f extract_mito_adaptive_streaming
export -f select_subspecies_reference
export -f get_mt_region_name
export -f process_bam_to_consensus
export -f cleanup_failed_srr
export -f safe_execute
export -f log_error
export -f log_success
export -f log_info
export -f log_warning
export -f monitor_progress
export -f atomic_increment
export -f atomic_append
export -f update_job_status
export -f setup_google_drive
export -f upload_to_google_drive
export -f ask_google_drive_upload

# Function to display parallel job progress summary
show_parallel_progress() {
    local job_type="$1"  # "aligned" or "nonaligned"
    local total_jobs="$2"
    local background_pid="$3"
    
    local progress_header="${CYAN}Parallel ${job_type} SRR Processing Progress${NC}"
    local start_time=$(date +%s)
    
    echo -e "\n${progress_header}"
    echo -e "${GRAY}$(printf '%.60s' "$(printf '%*s' 60 '' | tr ' ' '-')")${NC}"
    
    # Monitor parallel execution
    local last_completed=0
    local dots_count=0
    
    while kill -0 "$background_pid" 2>/dev/null; do
        local completed=$(find "$TMPDIR" -name "job_*_success.log" -type f 2>/dev/null | wc -l)
        local failed=$(find "$TMPDIR" -name "job_*_error.log" -type f -exec grep -l "FAILED:" {} \; 2>/dev/null | wc -l)
        local active=$((total_jobs - completed - failed))
        
        local elapsed=$(($(date +%s) - start_time))
        local mins=$((elapsed / 60))
        local secs=$((elapsed % 60))
        
        # Update progress display every 2 seconds with timestamp validation for accuracy
        dots_count=$(((dots_count + 1) % 4))
        local dots=$(printf "%.*s" $dots_count "...")
        
        if [[ "$USE_COLORS" == "true" ]]; then
            printf "\r${CLEAR_LINE}${BLUE}Status:${NC} ${GREEN}✓ $completed${NC} | ${RED}✗ $failed${NC} | ${YELLOW}⟳ $active${NC} active | ${GRAY}Time: ${mins}m ${secs}s${NC} $dots"
        else
            printf "\r  Status: [OK] $completed | [FAIL] $failed | [ACTIVE] $active | Time: ${mins}m ${secs}s $dots"
        fi
        
        # Show active job details - find currently active jobs (show all active jobs)
        local active_jobs=$(find "$TMPDIR" -name "job_*_status.txt" -type f -exec grep -l "STATUS=processing" {} \; 2>/dev/null)
        if [[ -n "$active_jobs" ]] && [[ $active -gt 0 ]]; then
            printf "\n"
            echo "$active_jobs" | while read -r status_file; do
                if [[ -f "$status_file" ]]; then
                    # Check if status file is fresh (modified within last 10 seconds)
                    local file_mod_time=$(stat -c %Y "$status_file" 2>/dev/null || echo "0")
                    local current_time=$(date +%s)
                    local file_age=$((current_time - file_mod_time))
                    local is_fresh=$([[ $file_age -le 10 ]] && echo "true" || echo "false")
                    
                    local job_id=$(grep "^JOB_ID=" "$status_file" 2>/dev/null | cut -d'=' -f2)
                    local srr=$(grep "^SRR=" "$status_file" 2>/dev/null | cut -d'=' -f2)
                    local current_file=$(grep "^CURRENT_FILE=" "$status_file" 2>/dev/null | cut -d'=' -f2)
                    local current_size=$(grep "^CURRENT_SIZE=" "$status_file" 2>/dev/null | cut -d'=' -f2)
                    local step=$(grep "^STEP=" "$status_file" 2>/dev/null | cut -d'=' -f2)
                    
                    if [[ -n "$job_id" && -n "$srr" ]]; then
                        if [[ -n "$current_file" && "$current_file" != "waiting..." ]]; then
                            # Only show current size if status file is fresh
                            if [[ "$is_fresh" == "true" ]]; then
                                if [[ "$USE_COLORS" == "true" ]]; then
                                    echo -e "  ${GRAY}Job $job_id:${NC} ${BOLD}$srr${NC} ${ARROW_SYMBOL} ${CYAN}$step${NC} ${ARROW_SYMBOL} ${YELLOW}$current_file${NC} (${GREEN}$current_size${NC})"
                                else
                                    echo "  Job $job_id: $srr -> $step -> $current_file ($current_size)"
                                fi
                            else
                                # Show stale data indicator when status file is old
                                if [[ "$USE_COLORS" == "true" ]]; then
                                    echo -e "  ${GRAY}Job $job_id:${NC} ${BOLD}$srr${NC} ${ARROW_SYMBOL} ${CYAN}$step${NC} ${ARROW_SYMBOL} ${YELLOW}$current_file${NC} (${GRAY}$current_size [${file_age}s ago]${NC})"
                                else
                                    echo "  Job $job_id: $srr -> $step -> $current_file ($current_size [${file_age}s ago])"
                                fi
                            fi
                        else
                            if [[ "$USE_COLORS" == "true" ]]; then
                                echo -e "  ${GRAY}Job $job_id:${NC} ${BOLD}$srr${NC} ${ARROW_SYMBOL} ${CYAN}$step${NC} ${ARROW_SYMBOL} ${YELLOW}starting...${NC}"
                            else
                                echo "  Job $job_id: $srr -> $step -> starting..."
                            fi
                        fi
                    fi
                fi
            done
        fi
        
        # Show recent activity from job logs
        if [[ $completed -gt $last_completed ]]; then
            printf "\n"
            local recent_logs=$(find "$TMPDIR" -name "job_*_success.log" -type f -newer "$TMPDIR/.progress_marker" 2>/dev/null || find "$TMPDIR" -name "job_*_success.log" -type f -mmin -1 2>/dev/null)
            if [[ -n "$recent_logs" ]]; then
                echo "$recent_logs" | while read -r log_file; do
                    if [[ -f "$log_file" ]]; then
                        local job_info=$(grep "SUCCESS:" "$log_file" 2>/dev/null | tail -1)
                        if [[ -n "$job_info" ]]; then
                            echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} $job_info"
                        fi
                    fi
                done
            fi
            last_completed=$completed
        fi
        
        sleep 2
    done
    
    # Final status
    local final_completed=$(find "$TMPDIR" -name "job_*_success.log" -type f 2>/dev/null | wc -l)
    local final_failed=$(find "$TMPDIR" -name "job_*_error.log" -type f -exec grep -l "FAILED:" {} \; 2>/dev/null | wc -l)
    local final_elapsed=$(($(date +%s) - start_time))
    local final_mins=$((final_elapsed / 60))
    local final_secs=$((final_elapsed % 60))
    
    printf "\r${CLEAR_LINE}"
    echo -e "${BOLD}Final Results:${NC} ${GREEN}✓ $final_completed${NC} completed, ${RED}✗ $final_failed${NC} failed"
    echo -e "${GRAY}Total time: ${final_mins}m ${final_secs}s${NC}"
    echo ""
    
    # Update progress marker for next time
    touch "$TMPDIR/.progress_marker" 2>/dev/null || true
}

# Export the function after it's defined
export -f show_parallel_progress

# Export all environment variables for parallel processing
# Core configuration
export OUTDIR REF ERROR_LOG SUCCESS_LOG TMPDIR TMP TEMP MOUNT
export USE_COLORS PROGRESS_UPDATE_INTERVAL USE_UNICODE
export FASTERQ_TEMP_DIR FASTERQ_OUTPUT_DIR
export ENABLE_GOOGLE_DRIVE AUTO_UPLOAD_GDRIVE

# Color variables (already set by setup_colors)
export RED GREEN YELLOW BLUE PURPLE CYAN WHITE GRAY NC
export BRIGHT_RED BRIGHT_GREEN BRIGHT_YELLOW BRIGHT_BLUE BRIGHT_PURPLE BRIGHT_CYAN
export BG_RED BG_GREEN BG_YELLOW BG_BLUE BOLD DIM UNDERLINE BLINK REVERSE CLEAR_LINE

# Symbol variables (already set by setup_colors) 
export SUCCESS_SYMBOL ERROR_SYMBOL WARNING_SYMBOL INFO_SYMBOL PROCESSING_SYMBOL
export ARROW_SYMBOL CHECK_SYMBOL CROSS_SYMBOL PROGRESS_SYMBOL GEAR_SYMBOL

# Tool-specific temp directories (already set above)
export SAMTOOLS_TEMP_DIR BCFTOOLS_TEMP_DIR JAVA_TMP_DIR _JAVA_OPTIONS
export GZIP_TMPDIR SORT_TMPDIR

# SRA environment variables (already set above)
export SRA_CACHEDIR NCBI_HOME VDB_ROOT NCBI_SETTINGS SRA_CACHE_DIR
export SRA_NO_AUTO_DOWNLOAD NCBI_VDB_QUALITY

# Export TOOLS_AVAILABLE associative array for parallel processing
# Since associative arrays can't be directly exported, we export each key-value pair
for tool in "${!TOOLS_AVAILABLE[@]}"; do
    export "TOOL_${tool//-/_}_AVAILABLE=${TOOLS_AVAILABLE[$tool]}"
done

# Initialize file-based counters for parallel processing consistency
rm -f "$TMPDIR/.successful_counter" "$TMPDIR/.failed_counter" "$TMPDIR/.processed_counter" 2>/dev/null
rm -f "$TMPDIR/.successful_srrs_array" "$TMPDIR/.failed_srrs_array" 2>/dev/null
echo "0" > "$TMPDIR/.successful_counter"
echo "0" > "$TMPDIR/.failed_counter" 
echo "0" > "$TMPDIR/.processed_counter"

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
    
    if [[ "$ENABLE_PARALLEL" == "true" ]]; then
        echo -e "${CYAN}${GEAR_SYMBOL}${NC} Using parallel processing with ${BOLD}$PARALLEL_JOBS${NC} jobs..."
        
        # Create job input file for parallel processing
        aligned_job_file="$TMPDIR/aligned_jobs.txt"
        rm -f "$aligned_job_file"
        
        for ((i=0; i<${#ALIGNED_SRRS[@]}; i++)); do
            echo "${ALIGNED_SRRS[$i]} aligned $((i+1))" >> "$aligned_job_file"
        done
        
        # Run parallel processing with enhanced progress monitoring
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Starting parallel processing of aligned SRRs..."
        
        # Start parallel processing in background
        parallel --jobs "$PARALLEL_JOBS" --colsep ' ' process_srr_parallel :::: "$aligned_job_file" &
        parallel_pid=$!
        
        # Show enhanced progress monitoring
        show_parallel_progress "aligned" "${#ALIGNED_SRRS[@]}" "$parallel_pid"
        
        # Wait for completion and check result
        wait "$parallel_pid"
        parallel_exit_code=$?
        
        if [[ $parallel_exit_code -eq 0 ]]; then
            echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Parallel processing of aligned SRRs completed successfully"
        else
            echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Some aligned SRRs failed during parallel processing (exit code: $parallel_exit_code)"
        fi
        
        # Read back counters
        SUCCESSFUL=$(cat "$TMPDIR/.successful_counter" 2>/dev/null || echo "0")
        FAILED=$(cat "$TMPDIR/.failed_counter" 2>/dev/null || echo "0")
        TOTAL_PROCESSED=$(cat "$TMPDIR/.processed_counter" 2>/dev/null || echo "0")
        
        # Read back arrays
        if [[ -f "$TMPDIR/.successful_srrs_array" ]]; then
            mapfile -t SUCCESSFUL_SRRS < "$TMPDIR/.successful_srrs_array"
        fi
        if [[ -f "$TMPDIR/.failed_srrs_array" ]]; then
            mapfile -t FAILED_SRRS < "$TMPDIR/.failed_srrs_array"
        fi
        
        # Clean up temporary files
        rm -f "$aligned_job_file" "$TMPDIR/.successful_counter" "$TMPDIR/.failed_counter" "$TMPDIR/.processed_counter"
        rm -f "$TMPDIR/.successful_srrs_array" "$TMPDIR/.failed_srrs_array"
        # Clean up job status files for aligned SRRs
        rm -f "$TMPDIR/job_"*"_status.txt" 2>/dev/null || true
        
    else
        # Sequential processing fallback
        aligned_index=0
        for SRR in "${ALIGNED_SRRS[@]}"; do
            ((TOTAL_PROCESSED++))
            ((aligned_index++))
            
            echo -e "\n${BG_BLUE}${WHITE} PROCESSING ${NC} ${BOLD}$SRR${NC} ${GRAY}(aligned ${aligned_index}/${#ALIGNED_SRRS[@]}, total ${TOTAL_PROCESSED})${NC}"
            
            process_aligned_srr "$SRR" "$aligned_index"
            
            echo -e "  ${BLUE}Progress:${NC} ${TOTAL_PROCESSED}/$((${#ALIGNED_SRRS[@]} + ${#NONALIGNED_SRRS[@]})) processed - ${SUCCESSFUL} successful, ${FAILED} failed"
            echo ""
        done
    fi
    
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
        
        if [[ "$ENABLE_PARALLEL" == "true" ]]; then
            echo -e "${CYAN}${GEAR_SYMBOL}${NC} Using parallel processing with ${BOLD}$PARALLEL_JOBS${NC} jobs..."
            
            # Create job input file for parallel processing
            nonaligned_job_file="$TMPDIR/nonaligned_jobs.txt"
            rm -f "$nonaligned_job_file"
            
            for ((i=0; i<${#NONALIGNED_SRRS[@]}; i++)); do
                echo "${NONALIGNED_SRRS[$i]} nonaligned $((i+1))" >> "$nonaligned_job_file"
            done
            
            # Run parallel processing with enhanced progress monitoring
            echo -e "${BLUE}${INFO_SYMBOL}${NC} Starting parallel processing of non-aligned SRRs..."
            
            # Start parallel processing in background
            parallel --jobs "$PARALLEL_JOBS" --colsep ' ' process_srr_parallel :::: "$nonaligned_job_file" &
            parallel_pid=$!
            
            # Show enhanced progress monitoring
            show_parallel_progress "non-aligned" "${#NONALIGNED_SRRS[@]}" "$parallel_pid"
            
            # Wait for completion and check result
            wait "$parallel_pid"
            parallel_exit_code=$?
            
            if [[ $parallel_exit_code -eq 0 ]]; then
                echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Parallel processing of non-aligned SRRs completed successfully"
            else
                echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Some non-aligned SRRs failed during parallel processing (exit code: $parallel_exit_code)"
            fi
            
            # Read back counters (add to existing totals)
            new_successful=$(cat "$TMPDIR/.successful_counter" 2>/dev/null || echo "0")
            new_failed=$(cat "$TMPDIR/.failed_counter" 2>/dev/null || echo "0")
            new_processed=$(cat "$TMPDIR/.processed_counter" 2>/dev/null || echo "0")
            
            SUCCESSFUL=$((SUCCESSFUL + new_successful))
            FAILED=$((FAILED + new_failed))
            TOTAL_PROCESSED=$((TOTAL_PROCESSED + new_processed))
            
            # Read back arrays (append to existing)
            if [[ -f "$TMPDIR/.successful_srrs_array" ]]; then
                mapfile -t new_successful_srrs < "$TMPDIR/.successful_srrs_array"
                SUCCESSFUL_SRRS+=("${new_successful_srrs[@]}")
            fi
            if [[ -f "$TMPDIR/.failed_srrs_array" ]]; then
                mapfile -t new_failed_srrs < "$TMPDIR/.failed_srrs_array"
                FAILED_SRRS+=("${new_failed_srrs[@]}")
            fi
            
            # Clean up temporary files
            rm -f "$nonaligned_job_file" "$TMPDIR/.successful_counter" "$TMPDIR/.failed_counter" "$TMPDIR/.processed_counter"
            rm -f "$TMPDIR/.successful_srrs_array" "$TMPDIR/.failed_srrs_array"
            # Clean up job status files for non-aligned SRRs
            rm -f "$TMPDIR/job_"*"_status.txt" 2>/dev/null || true
            
        else
            # Sequential processing fallback
            nonaligned_processed=0
            for SRR in "${NONALIGNED_SRRS[@]}"; do
                ((TOTAL_PROCESSED++))
                ((nonaligned_processed++))
                
                echo -e "\n${BG_YELLOW}${WHITE} PROCESSING ${NC} ${BOLD}$SRR${NC} ${GRAY}(non-aligned ${nonaligned_processed}/${#NONALIGNED_SRRS[@]}, total ${TOTAL_PROCESSED})${NC}"
                
                process_nonaligned_srr "$SRR" "$nonaligned_processed"
                
                echo -e "  ${BLUE}Progress:${NC} ${TOTAL_PROCESSED}/$((${#ALIGNED_SRRS[@]} + ${#NONALIGNED_SRRS[@]})) processed - ${SUCCESSFUL} successful, ${FAILED} failed"
                echo ""
            done
        fi
    else
        echo ""
        echo "User chose not to process non-aligned SRRs."
        echo "You can process them later by running this script again"
        echo "using the saved list: $OUTDIR/nonaligned_srrs.txt"
        echo ""
    fi
fi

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
    done < <(find "$source_dir" -name "*_mito_sequences.fasta" -type f -print0 2>/dev/null)
    
    printf '%s\n' "${unuploaded_files[@]}"
}

# Google Drive Upload Section
if [[ "$ENABLE_GOOGLE_DRIVE" == "true" && $SUCCESSFUL -gt 0 ]]; then
    # Use the specified upload directory
    local upload_source_dir="/mnt/data/results/mito_fasta"
    if [[ ! -d "$upload_source_dir" ]]; then
        upload_source_dir="$OUTDIR/mito_fasta"
    fi
    
    # Check for files that haven't been uploaded yet
    local unuploaded_files=($(get_unuploaded_files "$upload_source_dir"))
    local total_fasta_count=$(find "$upload_source_dir" -name "*_mito_sequences.fasta" -type f 2>/dev/null | wc -l)
    local unuploaded_count=${#unuploaded_files[@]}
    
    if [[ $total_fasta_count -gt 0 ]]; then
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Found $total_fasta_count total FASTA files, $unuploaded_count not yet uploaded"
        
        if [[ $unuploaded_count -gt 0 ]]; then
            echo -e "${BLUE}${INFO_SYMBOL}${NC} Auto-uploading new FASTA files to Google Drive..."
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
                
            else
                local upload_exit_code=$?
                echo -e "${RED}${ERROR_SYMBOL}${NC} Google Drive upload failed (exit code: $upload_exit_code)"
                echo "Google Drive upload: FAILED (exit code: $upload_exit_code)" >> "$ERROR_LOG"
            fi
        else
            echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} All FASTA files already uploaded to Google Drive"
            echo "Google Drive upload: SKIPPED (all files already uploaded)" >> "$SUCCESS_LOG"
        fi
    else
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} No FASTA files found for Google Drive upload."
    fi
elif [[ "$ENABLE_GOOGLE_DRIVE" == "false" ]]; then
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Google Drive upload disabled in configuration."
    echo "Google Drive upload: DISABLED" >> "$SUCCESS_LOG"
else
    echo -e "${YELLOW}${WARNING_SYMBOL}${NC} No successful processing results. Skipping Google Drive upload."
fi

# Final log entries
echo "Processing completed at $(date)" >> "$ERROR_LOG"
echo "Processing completed at $(date)" >> "$SUCCESS_LOG"
echo "SUMMARY: $SUCCESSFUL successful, $FAILED failed out of $TOTAL_PROCESSED total" >> "$ERROR_LOG"
echo "SUMMARY: $SUCCESSFUL successful, $FAILED failed out of $TOTAL_PROCESSED total" >> "$SUCCESS_LOG"

# Exit with appropriate code
if [[ $FAILED -gt 0 ]]; then
    echo "WARNING: Some SRR entries failed. Check logs for details."
    exit 1
else
    echo "All SRR entries processed successfully!"
    exit 0
fi
