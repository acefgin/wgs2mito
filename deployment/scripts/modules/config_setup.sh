#!/usr/bin/env bash
# Configuration and Environment Setup Module
# Handles all configuration variables, directory setup, and environment initialization

# ============================================================================
# CONFIGURATION SECTION
# ============================================================================

setup_configuration() {
    # Main configuration - modify these variables as needed
    # Use mounted volume directory for container compatibility
    export OUTDIR="${OUTDIR:-/pipeline/results}"
    export REF="${REF:-/pipeline/reference/reference_mt.fasta}"
    export ERROR_LOG="$OUTDIR/processing_errors.log"
    export SUCCESS_LOG="$OUTDIR/processing_success.log"

    # Parallel processing configuration
    export PARALLEL_JOBS="${PARALLEL_JOBS:-$(nproc)}"
    export THREADS_PER_JOB="${THREADS_PER_JOB:-2}"
    export ENABLE_PARALLEL="${ENABLE_PARALLEL:-true}"

    # Pipeline configuration
    export DEFAULT_ACCESSION_LIST="../data/accession_lst.txt"
    export THREADS=4  # Number of threads for alignment
    export CONSENSUS_ORGANISM="Mus musculus"
    export CONSENSUS_SEQUENCE_ID="NC_005089.1"

    # Display configuration
    export USE_COLORS=true  # Set to false to disable color output
    export PROGRESS_UPDATE_INTERVAL=5  # Seconds between progress updates
    export USE_UNICODE=true  # Set to false to disable unicode symbols

    # Alignment mode configuration - DEFAULT PIPELINE USES ALIGNMENT
    export ENABLE_ALIGNMENT_MODE="${ENABLE_ALIGNMENT_MODE:-true}"  # Default: true - alignment-based mitochondrial extraction
    export ALIGNMENT_MODE="${ALIGNMENT_MODE:-adaptive}"  # streaming, adaptive (default: adaptive for best results)
    export SUBSPECIES_REF="${SUBSPECIES_REF:-auto}"  # auto, musculus, castaneus, domesticus
    export PREFERRED_ALIGNER="${PREFERRED_ALIGNER:-minimap2}"  # minimap2, bwa (default: minimap2 for speed)
    export ENABLE_SUBSPECIES_DETECTION="${ENABLE_SUBSPECIES_DETECTION:-true}"  # Auto-detect subspecies from metadata

    # Google Drive upload configuration
    export ENABLE_GOOGLE_DRIVE="${ENABLE_GOOGLE_DRIVE:-true}"  # Set to false to disable Google Drive upload feature
    export AUTO_UPLOAD_GDRIVE="${AUTO_UPLOAD_GDRIVE:-false}"  # Set to true to automatically upload without asking
    export GDRIVE_SCRIPT_PATH="${GDRIVE_SCRIPT_PATH:-$(dirname "$0")/upload_to_gdrive.sh}"  # Path to upload_to_gdrive.sh script
    export GDRIVE_PARENT_FOLDER="${GDRIVE_PARENT_FOLDER:-}"  # Google Drive folder ID to upload to (optional)
    export GDRIVE_SHARED_DRIVE="${GDRIVE_SHARED_DRIVE:-false}"  # Set to true if uploading to a Shared Drive

    # Tool availability cache (populated by check_tool_availability)
    declare -A TOOLS_AVAILABLE
    export TOOLS_AVAILABLE

    # Initialize counters
    declare -i TOTAL_PROCESSED=0
    declare -i SUCCESSFUL=0
    declare -i FAILED=0
    declare -a FAILED_SRRS=()
    declare -a SUCCESSFUL_SRRS=()
    declare -a ALIGNED_SRRS=()
    declare -a NONALIGNED_SRRS=()
}

setup_storage_directories() {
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

    # Create output directories (no VCF directory needed in alignment-free mode)
    mkdir -p "$OUTDIR"/{bam,mito_fasta}

    # Create fasterq-dump specific temp directories on mounted volume
    echo "Setting up fasterq-dump temp directories..."
    export FASTERQ_TEMP_DIR="${MOUNT}/tmp/fasterq"
    export FASTERQ_OUTPUT_DIR="${OUTDIR}/mito_fasta"
    mkdir -p "$FASTERQ_TEMP_DIR" "$FASTERQ_OUTPUT_DIR"
    
    echo "Configured storage directories:"
    echo "  Output directory: $OUTDIR"
    echo "  Temp directory: $TMPDIR"
    echo "  fasterq-dump temp: $FASTERQ_TEMP_DIR"
}

# Color and formatting functions (define early so they can be used throughout)
setup_colors() {
    # Define all color variables
    local colors=(RED GREEN YELLOW BLUE PURPLE CYAN WHITE GRAY NC BRIGHT_RED BRIGHT_GREEN BRIGHT_YELLOW BRIGHT_BLUE BRIGHT_PURPLE BRIGHT_CYAN BG_RED BG_GREEN BG_YELLOW BG_BLUE BOLD DIM UNDERLINE BLINK REVERSE CLEAR_LINE)
    
    # Set default if not already set
    USE_COLORS="${USE_COLORS:-true}"
    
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
    USE_UNICODE="${USE_UNICODE:-true}"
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
    
    # Ensure colors are set up before using them
    if [[ -z "${BRIGHT_CYAN:-}" ]]; then
        setup_colors
    fi
    
    echo -e "\n${BRIGHT_CYAN}$border${NC}"
    echo -e "${BRIGHT_CYAN}$title${NC}"
    echo -e "${BRIGHT_CYAN}$border${NC}"
}

print_section() {
    local title="$1"
    local width=50
    local border=$(printf "%-${width}s" "" | tr ' ' '-')
    
    # Ensure colors are set up before using them
    if [[ -z "${CYAN:-}" ]]; then
        setup_colors
    fi
    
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

# Initialize all configuration
initialize_configuration() {
    setup_configuration
    setup_colors
    setup_storage_directories
}

# Initialize colors immediately when this module is loaded
# This ensures color variables are available for all subsequent modules
setup_colors

# Export functions for use in other modules
export -f setup_configuration
export -f setup_storage_directories
export -f setup_colors
export -f print_header
export -f print_section
export -f select_subspecies_reference
export -f get_mt_region_name
export -f initialize_configuration
