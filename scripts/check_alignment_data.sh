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
# Output: CSV report with columns: accession, has_alignment_data, original_format, alignment_files, alignment_urls_count, check_time, notes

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
    - original_format: true/false (presence of AlignInfo section)
    - alignment_files: detected file types (BAM,CRAM,SAM,etc.)
    - alignment_urls_count: number of alignment file URLs found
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

# Enhanced version of the check_data_access_page function from mt_processor.sh (using backend API)
check_alignment_data() {
    local srr="$1"
    
    log "Checking alignment data for $srr..."
    
    # Initialize result structure
    local has_alignment="unknown"
    local original_format="false"
    local alignment_files=""
    local alignment_urls_count=0
    local notes=""
    local check_time
    check_time=$(date +'%F %T')
    
    # Use the backend API that provides XML data instead of the HTML frontend
    local api_url="https://trace.ncbi.nlm.nih.gov/Traces/sra-db-be/run?acc=${srr}&display=data-access"
    local temp_xml="${TMPDIR}/data_access_${srr}_$$.xml"
    
    # Download the API response with timeout
    if ! timeout "$TIMEOUT_DURATION" curl -s -L -o "$temp_xml" "$api_url" 2>/dev/null; then
        notes="Failed to fetch API data"
        has_alignment="unknown"
    elif [[ ! -s "$temp_xml" ]]; then
        notes="Empty or invalid API response"
        has_alignment="unknown"
    elif ! head -1 "$temp_xml" | grep -q "<?xml"; then
        notes="Invalid XML response"
        has_alignment="unknown"
    else
        # Parse the XML content
        local has_alignment_info=false
        local has_original_bam=false
        local alignment_urls=()
        local found_file_types=()
        
        # Check for AlignInfo section (indicates aligned data exists)
        if grep -q "<AlignInfo" "$temp_xml"; then
            has_alignment_info=true
            original_format="true"  # AlignInfo indicates original aligned data
        fi
        
        # Look for BAM/CRAM files with supertype="Original" (original alignment files)
        local original_files
        original_files=$(grep -E 'supertype="Original".*semantic_name="(bam|cram|sam)"' "$temp_xml" 2>/dev/null || true)
        
        if [[ -n "$original_files" ]]; then
            has_original_bam=true
            
            # Extract file types and URLs
            while IFS= read -r line; do
                if [[ -n "$line" ]]; then
                    # Extract semantic_name (file type)
                    if [[ "$line" =~ semantic_name=\"([^\"]+)\" ]]; then
                        local file_type="${BASH_REMATCH[1]^^}"  # Convert to uppercase
                        if [[ ! " ${found_file_types[*]} " =~ " ${file_type} " ]]; then
                            found_file_types+=("$file_type")
                        fi
                    fi
                    
                    # Extract URL
                    if [[ "$line" =~ url=\"([^\"]+)\" ]]; then
                        local file_url="${BASH_REMATCH[1]}"
                        alignment_urls+=("$file_url")
                    fi
                fi
            done <<< "$original_files"
        fi
        
        # Also check for any BAM/CRAM files (even if not marked as "Original")
        if [[ "$has_original_bam" == "false" ]]; then
            local any_bam_files
            any_bam_files=$(grep -E 'semantic_name="(bam|cram|sam)"' "$temp_xml" 2>/dev/null || true)
            
            if [[ -n "$any_bam_files" ]]; then
                has_original_bam=true
                
                # Extract file types and URLs
                while IFS= read -r line; do
                    if [[ -n "$line" ]]; then
                        # Extract semantic_name (file type)
                        if [[ "$line" =~ semantic_name=\"([^\"]+)\" ]]; then
                            local file_type="${BASH_REMATCH[1]^^}"  # Convert to uppercase
                            if [[ ! " ${found_file_types[*]} " =~ " ${file_type} " ]]; then
                                found_file_types+=("$file_type")
                            fi
                        fi
                        
                        # Extract URL
                        if [[ "$line" =~ url=\"([^\"]+)\" ]]; then
                            alignment_urls+=("${BASH_REMATCH[1]}")
                        fi
                    fi
                done <<< "$any_bam_files"
            fi
        fi
        
        # Set alignment files list
        if [[ ${#found_file_types[@]} -gt 0 ]]; then
            alignment_files=$(IFS=,; echo "${found_file_types[*]}")
        fi
        
        # Count alignment URLs
        alignment_urls_count=${#alignment_urls[@]}
        
        # Determine final result
        if [[ "$has_alignment_info" == "true" && "$has_original_bam" == "true" ]]; then
            has_alignment="yes"
            notes="Alignment data confirmed available (AlignInfo + alignment files)"
        elif [[ "$has_alignment_info" == "true" ]] || [[ "$has_original_bam" == "true" ]]; then
            has_alignment="yes"
            if [[ "$has_alignment_info" == "true" ]]; then
                notes="Alignment data likely available (AlignInfo found)"
            else
                notes="Alignment files found (${alignment_files})"
            fi
        else
            has_alignment="no"
            notes="No alignment data found"
        fi
    fi
    
    # Clean up temporary file
    rm -f "$temp_xml"
    
    # Echo result as a formatted string (updated column name from s3_urls_count to alignment_urls_count)
    echo "${srr},${has_alignment},${original_format},${alignment_files},${alignment_urls_count},${check_time},${notes}"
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
echo "accession,has_alignment_data,original_format,alignment_files,alignment_urls_count,check_time,notes" >&$OUTPUT_FD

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
