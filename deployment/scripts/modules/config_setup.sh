#!/usr/bin/env bash
# Configuration and Environment Setup Module
# Handles all configuration variables, directory setup, and environment initialization

# Load mm10 chromosome mapping for naming convention translation
load_mm10_mapping() {
    local mapping_file="/pipeline/reference/mm10_chromosome_mapping.json"
    if [[ -f "$mapping_file" ]]; then
        export MM10_MAPPING_FILE="$mapping_file"
    else
        echo "Warning: mm10 mapping file not found at $mapping_file"
    fi
}

# Translate chromosome names between different conventions
translate_chromosome_name() {
    local input_name="$1"
    local target_convention="$2"  # "UCSC", "Ensembl", "RefSeq", or "GenBank"
    
    if [[ ! -f "$MM10_MAPPING_FILE" ]]; then
        echo "$input_name"  # Return as-is if no mapping available
        return
    fi
    
    # Handle mitochondrial chromosome name translation
    case "$input_name" in
        "chrM"|"MT"|"NC_005089.1")
            case "$target_convention" in
                "UCSC") echo "chrM" ;;
                "Ensembl") echo "MT" ;;
                "RefSeq") echo "NC_005089.1" ;;
                *) echo "$input_name" ;;
            esac
            ;;
        *)
            echo "$input_name"  # Return as-is for non-mitochondrial chromosomes
            ;;
    esac
}

# Detect the original reference convention from SRA data
detect_reference_convention() {
    local srr="$1"
    local header_file="$TMPDIR/header_cache/${srr}_header.sam"
    
    if [[ -f "$header_file" ]]; then
        if grep -q "@SQ.*SN:chr" "$header_file"; then
            echo "UCSC"
        elif grep -q "@SQ.*SN:NC_" "$header_file"; then
            echo "RefSeq"
        elif grep -q "@SQ.*SN:MT" "$header_file"; then
            echo "Ensembl"
        else
            echo "unknown"
        fi
    else
        echo "unknown"
    fi
}

# ============================================================================
# CONFIGURATION SECTION
# ============================================================================

setup_configuration() {
    # Load chromosome naming mapping
    load_mm10_mapping
    
    # Main configuration - modify these variables as needed
    # OUTDIR will be set later in setup_storage_directories() based on environment detection
    export OUTDIR="${OUTDIR:-}"
    export REF="${REF:-/pipeline/reference/reference_mt.fasta}"
    # Log paths will be set after OUTDIR is configured in setup_storage_directories()

    # Parallel processing configuration
    export PARALLEL_JOBS="${PARALLEL_JOBS:-$(nproc)}"
    export THREADS_PER_JOB="${THREADS_PER_JOB:-4}"
    export ENABLE_PARALLEL="${ENABLE_PARALLEL:-true}"
    export ENABLE_UNIFIED_PARALLEL="${ENABLE_UNIFIED_PARALLEL:-true}"  # Run aligned and non-aligned SRRs simultaneously
    
    # Enhanced pipeline features based on research findings
    export CALL_CONSENSUS="${CALL_CONSENSUS:-1}"         # 1=do enhanced GATK-style consensus, 0=skip
    export MARKDUP="${MARKDUP:-1}"                       # 1=mark duplicates, 0=skip
    export FAST_PATH_ONLY="${FAST_PATH_ONLY:-0}"         # 1=do not fallback to FASTQ path
    export MIN_FREE_GB="${MIN_FREE_GB:-30}"              # Minimum free disk space in GB
    export MAX_RETRIES="${MAX_RETRIES:-3}"               # Maximum retry attempts
    export RETRY_DELAY="${RETRY_DELAY:-10}"              # Base retry delay in seconds
    export SRA_CACHE="${SRA_CACHE:-/mnt/data/results/sra_cache}"  # SRA cache directory
    
    # Streaming optimization features
    export STREAMING_FIRST="${STREAMING_FIRST:-1}"       # 1=prefer streaming over downloads, 0=prefer local cache
    export USE_AWS_S3="${USE_AWS_S3:-1}"                 # 1=use AWS S3 paths for better performance, 0=direct SRR
    export QUALITY_THRESHOLD="${QUALITY_THRESHOLD:-20}"  # Minimum mapping quality for mitochondrial reads

    # Pipeline configuration
    export DEFAULT_ACCESSION_LIST="/data/accession_lst.txt"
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
    # Enhanced storage configuration - use /mnt/data/results as base directory (host) or /pipeline/results (container)
    if [[ -d "/pipeline/results" ]]; then
        # Container environment - use container paths
        export MOUNT="/pipeline/results"
        export OUTDIR="/pipeline/results"
        export TMPDIR="/pipeline/results/temp"
        export TMP="/pipeline/results/temp"
        export TEMP="/pipeline/results/temp"
        export SRA_CACHE="${SRA_CACHE:-/pipeline/results/sra_cache}"
        mkdir -p "$OUTDIR" "$TMPDIR" "$SRA_CACHE"
        echo "Using pipeline results for all outputs: $OUTDIR"
        echo "Using pipeline results for temporary files: $TMPDIR"
        echo "Using pipeline results for SRA cache: $SRA_CACHE"
    elif [[ -d "/mnt/data" ]]; then
        # Host environment - use host paths
        export MOUNT="/mnt/data/results"
        export OUTDIR="/mnt/data/results"
        export TMPDIR="/mnt/data/results/temp"
        export TMP="/mnt/data/results/temp"
        export TEMP="/mnt/data/results/temp"
        export SRA_CACHE="${SRA_CACHE:-/mnt/data/results/sra_cache}"
        # Create all required directories
        mkdir -p "$OUTDIR" "$TMPDIR" "$SRA_CACHE"
        echo "Using /mnt/data/results for all outputs: $OUTDIR"
        echo "Using /mnt/data/results for temporary files: $TMPDIR"
        echo "Using /mnt/data/results for SRA cache: $SRA_CACHE"
    elif [[ -d "/mnt/data1" ]]; then
        export MOUNT="/mnt/data1"
        export OUTDIR="/mnt/data1"
        export TMPDIR="/mnt/data1/tmp"
        export TMP="/mnt/data1/tmp"
        export TEMP="/mnt/data1/tmp"
        export SRA_CACHE="${SRA_CACHE:-/mnt/data1/sra_cache}"
        mkdir -p "$OUTDIR" "$TMPDIR" "$SRA_CACHE"
        echo "Using large storage for all outputs: $OUTDIR"
        echo "Using large storage for temporary files: $TMPDIR"
        echo "Using large storage for SRA cache: $SRA_CACHE"

    else
        export MOUNT="/tmp"
        export OUTDIR="/tmp"
        export TMPDIR="/tmp"
        export TMP="/tmp"
        export TEMP="/tmp"
        export SRA_CACHE="${SRA_CACHE:-/tmp/sra_cache}"
        mkdir -p "$OUTDIR" "$SRA_CACHE"
        echo "Warning: Using default /tmp for all outputs: $OUTDIR"
        echo "Warning: Using default /tmp for temporary files: $TMPDIR"
        echo "Warning: Using default /tmp for SRA cache: $SRA_CACHE"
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

    # Create fasterq-dump specific temp directories
    echo "Setting up fasterq-dump temp directories..."
    export FASTERQ_TEMP_DIR="$TMPDIR/fasterq"
    export FASTERQ_OUTPUT_DIR="$OUTDIR/mito_fasta"
    mkdir -p "$FASTERQ_TEMP_DIR" "$FASTERQ_OUTPUT_DIR"
    
    # Set SRA toolkit temporary directory environment variables to prevent
    # fasterq-dump from creating temp directories in unintended locations
    export VDB_CONFIG="$TMPDIR"
    export VDB_TEMPDIR="$FASTERQ_TEMP_DIR"
    export NCBI_VDB_CACHE_SIZE="2g"
    export NCBI_VDB_TMPDIR="$FASTERQ_TEMP_DIR"
    
    # Set log paths now that OUTDIR is configured
    export ERROR_LOG="$OUTDIR/processing_errors.log"
    export SUCCESS_LOG="$OUTDIR/processing_success.log"
    
    echo "Configured storage directories:"
    echo "  Output directory: $OUTDIR"
    echo "  Temp directory: $TMPDIR"
    echo "  SRA cache: $SRA_CACHE"
    echo "  fasterq-dump temp: $FASTERQ_TEMP_DIR"
    echo "  Error log: $ERROR_LOG"
    echo "  Success log: $SUCCESS_LOG"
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

# Subspecies reference selection function with cached reference support
select_subspecies_reference() {
    local srr="$1"
    
    # Define reference paths (check cached references first, then mounted, then local)
    local mus_ref=""
    local cas_ref=""
    local dom_ref=""
    
    # Try cached references first (from reference setup)
    local ref_cache_dir="$TMPDIR/reference_cache"
    if [[ -f "$ref_cache_dir/NC_010339.1 M.m.musculus.fasta" ]]; then
        mus_ref="$ref_cache_dir/NC_010339.1 M.m.musculus.fasta"
        cas_ref="$ref_cache_dir/NC_012387.1 M.m.castaneus.fasta"
        dom_ref="$ref_cache_dir/NC_006914.1 M.m.domesticus.fasta"
    # Try mounted reference directory
    elif [[ -f "/pipeline/reference/NC_010339.1 M.m.musculus.fasta" ]]; then
        mus_ref="/pipeline/reference/NC_010339.1 M.m.musculus.fasta"
        cas_ref="/pipeline/reference/NC_012387.1 M.m.castaneus.fasta"
        dom_ref="/pipeline/reference/NC_006914.1 M.m.domesticus.fasta"
    # Try local reference directory
    elif [[ -f "reference/NC_010339.1 M.m.musculus.fasta" ]]; then
        mus_ref="reference/NC_010339.1 M.m.musculus.fasta"
        cas_ref="reference/NC_012387.1 M.m.castaneus.fasta"
        dom_ref="reference/NC_006914.1 M.m.domesticus.fasta"
    else
        # Fallback to default reference if subspecies references not found
        echo "$REF"
        return
    fi
    
    if [[ "$SUBSPECIES_REF" == "auto" && "$ENABLE_SUBSPECIES_DETECTION" == "true" ]]; then
        # Detect original reference convention from SRA data
        local original_convention=$(detect_reference_convention "$srr")
        
        # Check if SRA data was originally mapped to mm10 mitochondrial reference
        local header_file="$TMPDIR/header_cache/${srr}_header.sam"
        local uses_mm10_mito=false
        if [[ -f "$header_file" ]] && grep -q "SN:chrM.*LN:16299" "$header_file"; then
            uses_mm10_mito=true
            echo "[${srr}] DEBUG: Detected mm10 mitochondrial reference (chrM, 16299bp) - original convention: $original_convention"
        fi
        
        # Try to detect subspecies from SRA metadata or sample name
        # Enhanced detection that considers reference compatibility
        case "$srr" in
            *musculus*|*MUSCULUS*) echo "$mus_ref" ;;
            *castaneus*|*CASTANEUS*) echo "$cas_ref" ;;
            *domesticus*|*DOMESTICUS*) echo "$dom_ref" ;;
            *) 
                # For unspecified subspecies, consider original reference compatibility
                if [[ "$uses_mm10_mito" == "true" ]]; then
                    # If data was originally mapped to mm10 chrM, musculus reference is most compatible
                    echo "[${srr}] DEBUG: SRA uses mm10 reference, selecting musculus reference for compatibility"
                    echo "$mus_ref"
                elif [[ -f "$mus_ref" ]]; then
                    echo "$mus_ref"
                else
                    echo "$REF"
                fi
                ;;
        esac
    else
        case "$SUBSPECIES_REF" in
            "musculus") echo "$mus_ref" ;;
            "castaneus") echo "$cas_ref" ;;
            "domesticus") echo "$dom_ref" ;;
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
export -f detect_reference_convention
export -f initialize_configuration
