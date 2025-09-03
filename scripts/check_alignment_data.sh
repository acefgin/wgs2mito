#!/usr/bin/env bash
set -euo pipefail

# check_alignment_data.sh
# A helper script to quickly check whether SRA accessions have alignment data available
# 
# Usage:
#   bash check_alignment_data.sh SRR123456 [SRR789012 ...]           # Check individual accessions
#   bash check_alignment_data.sh -f accessions.txt                   # Check accessions from file
#   bash check_alignment_data.sh -f accessions.txt -o report.csv     # Save report to file
#
# Output: CSV report with columns: accession, has_alignment_data, original_format, alignment_files, s3_urls_count, check_time, notes

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_NAME="$(basename "${BASH_SOURCE[0]}")"

# Default values
OUTPUT_FILE=""
INPUT_FILE=""
ACCESSIONS=()
TMPDIR="${TMPDIR:-/tmp}"
TIMEOUT_DURATION=30

# ---------- Help and usage -------------------------------------------------
show_help() {
    cat << EOF
$SCRIPT_NAME - Check SRA accessions for alignment data availability

USAGE:
    $SCRIPT_NAME [OPTIONS] [ACCESSIONS...]
    $SCRIPT_NAME -f INPUT_FILE [OPTIONS]

DESCRIPTION:
    This script checks whether SRA accessions have pre-aligned data available
    by examining the NCBI data access pages. It generates a report showing
    which accessions have alignment files (BAM/CRAM/SAM) available.

OPTIONS:
    -f FILE         Read accessions from file (one per line, # comments allowed)
    -o FILE         Output report to file (default: stdout)
    -t SECONDS      Timeout for each web request (default: 30)
    -h, --help      Show this help message

EXAMPLES:
    # Check single accession
    $SCRIPT_NAME SRR123456

    # Check multiple accessions
    $SCRIPT_NAME SRR123456 SRR789012 SRR345678

    # Check accessions from file
    $SCRIPT_NAME -f my_accessions.txt

    # Save report to CSV file
    $SCRIPT_NAME -f my_accessions.txt -o alignment_report.csv

    # Use custom timeout
    $SCRIPT_NAME -t 60 -f my_accessions.txt -o report.csv

INPUT FILE FORMAT:
    One accession per line. Lines starting with # are ignored.
    Example:
        # Mouse mitochondrial samples
        SRR123456
        SRR789012
        # SRR345678  # This line is ignored
        SRR999999

OUTPUT FORMAT:
    CSV with columns:
    - accession: SRA accession ID
    - has_alignment_data: yes/no/unknown
    - original_format: true/false (presence of "Original format" section)
    - alignment_files: detected file types (BAM,CRAM,SAM,etc.)
    - s3_urls_count: number of S3 URLs found
    - check_time: timestamp of check
    - notes: additional information or error messages

DEPENDENCIES:
    - curl (for web requests)
    - grep, sed, awk (standard Unix tools)

EOF
}

# ---------- Argument parsing -----------------------------------------------
while [[ $# -gt 0 ]]; do
    case $1 in
        -f|--file)
            INPUT_FILE="$2"
            shift 2
            ;;
        -o|--output)
            OUTPUT_FILE="$2"
            shift 2
            ;;
        -t|--timeout)
            TIMEOUT_DURATION="$2"
            shift 2
            ;;
        -h|--help)
            show_help
            exit 0
            ;;
        -*)
            echo "ERROR: Unknown option $1" >&2
            echo "Use -h for help" >&2
            exit 1
            ;;
        *)
            ACCESSIONS+=("$1")
            shift
            ;;
    esac
done

# ---------- Input validation -----------------------------------------------
if [[ -n "$INPUT_FILE" && ${#ACCESSIONS[@]} -gt 0 ]]; then
    echo "ERROR: Cannot specify both -f and individual accessions" >&2
    exit 1
fi

if [[ -z "$INPUT_FILE" && ${#ACCESSIONS[@]} -eq 0 ]]; then
    echo "ERROR: Must specify either -f INPUT_FILE or individual accessions" >&2
    echo "Use -h for help" >&2
    exit 1
fi

if [[ -n "$INPUT_FILE" && ! -f "$INPUT_FILE" ]]; then
    echo "ERROR: Input file '$INPUT_FILE' not found" >&2
    exit 1
fi

# Check dependencies
if ! command -v curl >/dev/null 2>&1; then
    echo "ERROR: curl is required but not found" >&2
    exit 1
fi

# ---------- Utility functions ----------------------------------------------
log() {
    echo "[$(date +'%F %T')] $*" >&2
}

# Enhanced version of the check_data_access_page function from mt_pipeline.sh
check_alignment_data() {
    local srr="$1"
    
    log "Checking alignment data for $srr..."
    
    # Initialize result structure
    local has_alignment="unknown"
    local original_format="false"
    local alignment_files=""
    local s3_urls_count=0
    local notes=""
    local check_time
    check_time=$(date +'%F %T')
    
    local data_access_url="https://trace.ncbi.nlm.nih.gov/Traces/?view=run_browser&acc=${srr}&display=data-access"
    local temp_page="${TMPDIR}/data_access_${srr}_$$.html"
    
    # Download the data access page with timeout
    if ! timeout "$TIMEOUT_DURATION" curl -s -L -o "$temp_page" "$data_access_url" 2>/dev/null; then
        notes="Failed to fetch data access page"
        has_alignment="unknown"
    elif [[ ! -s "$temp_page" ]]; then
        notes="Empty or invalid data access page"
        has_alignment="unknown"
    else
        # Parse the page content
        local has_original_format=false
        local has_bam_files=false
        local s3_urls=()
        
        # Check for "Original format" section
        if grep -qi "original format" "$temp_page"; then
            has_original_format=true
            original_format="true"
        fi
        
        # Check for alignment file indicators (BAM, CRAM, SAM, etc.)
        local alignment_patterns="\.bam\b\|\.cram\b\|\.sam\b\|\.sra.*align\|original.*format.*bam\|original.*format.*cram"
        
        # Create a filtered version without JavaScript/script content
        local filtered_content
        filtered_content=$(grep -v "\.js\|<script\|javascript" "$temp_page" 2>/dev/null || true)
        
        if echo "$filtered_content" | grep -qi "$alignment_patterns"; then
            has_bam_files=true
            
            # Identify specific file types found
            local found_types=()
            if echo "$filtered_content" | grep -qi "\.bam\b"; then
                found_types+=("BAM")
            fi
            if echo "$filtered_content" | grep -qi "\.cram\b"; then
                found_types+=("CRAM")
            fi
            if echo "$filtered_content" | grep -qi "\.sam\b"; then
                found_types+=("SAM")
            fi
            if echo "$filtered_content" | grep -qi "\.sra.*align"; then
                found_types+=("SRA-aligned")
            fi
            
            if [[ ${#found_types[@]} -gt 0 ]]; then
                alignment_files=$(IFS=,; echo "${found_types[*]}")
            fi
        fi
        
        # Count S3 URLs
        local s3_pattern='https://[^"]*\.s3\.amazonaws\.com[^"]*'
        while IFS= read -r url; do
            if [[ -n "$url" ]]; then
                ((s3_urls_count++))
            fi
        done < <(grep -oE "$s3_pattern" "$temp_page" 2>/dev/null || true)
        
        # Determine final result
        if [[ "$has_original_format" == "true" && "$has_bam_files" == "true" ]]; then
            has_alignment="yes"
            notes="Both original format section and alignment files found"
        elif [[ "$has_original_format" == "true" || "$has_bam_files" == "true" ]]; then
            has_alignment="yes"
            if [[ "$has_original_format" == "true" ]]; then
                notes="Original format section found"
            else
                notes="Alignment file indicators found"
            fi
        else
            has_alignment="no"
            notes="No alignment data indicators found"
        fi
    fi
    
    # Clean up temporary file
    rm -f "$temp_page"
    
    # Echo result as a formatted string
    echo "${srr},${has_alignment},${original_format},${alignment_files},${s3_urls_count},${check_time},${notes}"
}

# ---------- Load accessions ------------------------------------------------
if [[ -n "$INPUT_FILE" ]]; then
    log "Reading accessions from $INPUT_FILE"
    while IFS= read -r line; do
        # Skip empty lines and comments
        line=$(echo "$line" | sed 's/^[[:space:]]*//' | sed 's/[[:space:]]*$//')
        if [[ -n "$line" && ! "$line" =~ ^# ]]; then
            ACCESSIONS+=("$line")
        fi
    done < "$INPUT_FILE"
fi

if [[ ${#ACCESSIONS[@]} -eq 0 ]]; then
    echo "ERROR: No accessions found to process" >&2
    exit 1
fi

log "Found ${#ACCESSIONS[@]} accessions to check"

# ---------- Process accessions ---------------------------------------------
# Prepare output
if [[ -n "$OUTPUT_FILE" ]]; then
    exec 3>"$OUTPUT_FILE"
    OUTPUT_FD=3
else
    OUTPUT_FD=1
fi

# Write CSV header
echo "accession,has_alignment_data,original_format,alignment_files,s3_urls_count,check_time,notes" >&$OUTPUT_FD

# Process each accession
for i in "${!ACCESSIONS[@]}"; do
    accession="${ACCESSIONS[$i]}"
    progress="$((i + 1))/${#ACCESSIONS[@]}"
    
    log "Processing $accession ($progress)"
    
    # Check alignment data
    result=$(check_alignment_data "$accession")
    if [[ -n "$result" ]]; then
        echo "$result" >&$OUTPUT_FD
    else
        # Fallback for any unexpected errors
        check_time=$(date +'%F %T')
        echo "$accession,unknown,false,,0,$check_time,Unexpected error during check" >&$OUTPUT_FD
    fi
    
    # Small delay to be respectful to NCBI servers
    sleep 0.5
done

# Close output file if used
if [[ -n "$OUTPUT_FILE" ]]; then
    exec 3>&-
    log "Report saved to $OUTPUT_FILE"
else
    log "Report completed"
fi

log "Finished checking ${#ACCESSIONS[@]} accessions"
