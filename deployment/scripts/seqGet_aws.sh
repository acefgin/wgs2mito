#!/bin/bash
# Minimal Container-Based MT Pipeline
# Based on the validated run_background.sh but optimized for containers
# 
# This script runs the validated MT pipeline in a containerized environment
# with minimal complexity and maximum reliability.

set -euo pipefail

# Get script directory for relative paths
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Container-specific paths
PIPELINE_ROOT="/pipeline"
DATA_DIR="${PIPELINE_ROOT}/data"
RESULTS_DIR="${PIPELINE_ROOT}/results"
REFERENCE_DIR="${PIPELINE_ROOT}/reference"
SCRIPTS_DIR="${PIPELINE_ROOT}/scripts"

# Default reference file (can be overridden)
DEFAULT_REF="${REFERENCE_DIR}/reference_mt.fasta"

# Function to filter out verbose progress output
filter_progress_spam() {
    grep -v -E "^[[:space:]]*[0-9]+\.[0-9]+%([[:space:]]+[0-9]+\.[0-9]+%)*[[:space:]]*$" | \
    grep -v -E "^[[:space:]]*-[[:space:]]*[0-9]+\.[0-9]+%([[:space:]]+[0-9]+\.[0-9]+%)*[[:space:]]*$" | \
    grep -v -E "^[[:space:]]*[0-9]+\.[0-9]+%-([[:space:]]*[0-9]+\.[0-9]+%)*[[:space:]]*$" | \
    grep -E "." || true
}

# Simple logging functions
log() { echo "[$(date +'%F %T')] $*" >&2; }
log_error() { echo "[$(date +'%F %T')] ERROR: $*" >&2; }
log_success() { echo "[$(date +'%F %T')] SUCCESS: $*" >&2; }

# Check if Google Drive upload is available
check_gdrive_available() {
    if [[ -f "$SCRIPTS_DIR/gdrive_upload.sh" ]] && [[ -x "$SCRIPTS_DIR/gdrive_upload.sh" ]]; then
        return 0
    else
        return 1
    fi
}

# Usage function
usage() {
    echo "Usage: $0 <srr_list.txt> [reference.fasta] [output_dir] [options...]"
    echo ""
    echo "Arguments:"
    echo "  srr_list.txt    File containing SRR accessions (one per line)"
    echo "  reference.fasta Reference MT genome (default: $DEFAULT_REF)"
    echo "  output_dir      Output directory (default: $RESULTS_DIR)"
    echo ""
    echo "Options:"
    echo "  --threads N     Threads per job (default: 4)"
    echo "  --jobs P        Parallel jobs (default: 2)"
    echo "  --background    Run in background with logging"
    echo "  --help          Show this help"
    echo ""
    echo "Environment Variables:"
    echo "  ENABLE_GDRIVE   Enable Google Drive upload (true/false)"
    echo "  AUTO_UPLOAD     Auto-upload without prompting (true/false)"
    echo ""
    echo "Examples:"
    echo "  # Simple run"
    echo "  $0 accessions.txt"
    echo ""
    echo "  # Background run with custom settings"
    echo "  $0 accessions.txt --background --threads 8 --jobs 4"
    echo ""
    echo "  # With Google Drive upload"
    echo "  ENABLE_GDRIVE=true $0 accessions.txt"
}

# Parse arguments
SRR_LIST=""
REFERENCE="$DEFAULT_REF"
OUTDIR="$RESULTS_DIR"
THREADS=4
JOBS=2
BACKGROUND=false

while [[ $# -gt 0 ]]; do
    case $1 in
        --help|-h)
            usage
            exit 0
            ;;
        --threads)
            THREADS="$2"
            shift 2
            ;;
        --jobs)
            JOBS="$2"
            shift 2
            ;;
        --background)
            BACKGROUND=true
            shift
            ;;
        --*)
            log_error "Unknown option: $1"
            usage
            exit 1
            ;;
        *)
            if [[ -z "$SRR_LIST" ]]; then
                SRR_LIST="$1"
            elif [[ "$1" == *.fasta ]] || [[ "$1" == *.fa ]]; then
                REFERENCE="$1"
            elif [[ -z "$OUTDIR" ]] || [[ "$OUTDIR" == "$RESULTS_DIR" ]]; then
                OUTDIR="$1"
            else
                log_error "Too many arguments: $1"
                usage
                exit 1
            fi
            shift
            ;;
    esac
done

# Validate required arguments
if [[ -z "$SRR_LIST" ]]; then
    log_error "SRR list file is required"
    usage
    exit 1
fi

# Check if input file exists
if [[ ! -f "$SRR_LIST" ]]; then
    log_error "SRR list file not found: $SRR_LIST"
    
    # Try to find it in common locations
    for search_path in "$DATA_DIR/$SRR_LIST" "$PIPELINE_ROOT/$SRR_LIST" "./$SRR_LIST"; do
        if [[ -f "$search_path" ]]; then
            log "Found SRR list at: $search_path"
            SRR_LIST="$search_path"
            break
        fi
    done
    
    if [[ ! -f "$SRR_LIST" ]]; then
        log_error "Could not find SRR list file. Available files:"
        find "$DATA_DIR" -name "*.txt" 2>/dev/null | head -10 || true
        exit 1
    fi
fi

# Check if reference exists
if [[ ! -f "$REFERENCE" ]]; then
    log_error "Reference file not found: $REFERENCE"
    exit 1
fi

# Ensure output directory exists
mkdir -p "$OUTDIR"

# Get current timestamp for logging
TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
LOG_FILE="$OUTDIR/mt_pipeline_${TIMESTAMP}.log"

log "Starting Minimal MT Pipeline"
log "SRR list: $SRR_LIST"
log "Reference: $REFERENCE"
log "Output directory: $OUTDIR"
log "Threads per job: $THREADS"
log "Parallel jobs: $JOBS"
log "Background mode: $BACKGROUND"

# Count total SRRs
TOTAL_SRRS=$(grep -v '^#' "$SRR_LIST" | grep -v '^[[:space:]]*$' | wc -l)
log "Total SRRs to process: $TOTAL_SRRS"

# Check if we have the validated pipeline scripts
if [[ ! -f "$SCRIPTS_DIR/mt_batch.sh" ]]; then
    log_error "mt_batch.sh not found at $SCRIPTS_DIR/mt_batch.sh"
    log_error "This script requires the validated pipeline components"
    exit 1
fi

# Function to run the pipeline
run_pipeline() {
    log "=========================================="
    log "STARTING MITOCHONDRIAL PIPELINE"
    log "=========================================="
    
    # Run the validated batch processor
    if "$SCRIPTS_DIR/mt_batch.sh" "$SRR_LIST" "$REFERENCE" "$OUTDIR" --threads "$THREADS" --jobs "$JOBS" | filter_progress_spam; then
        PIPELINE_EXIT_CODE=0
        log_success "Pipeline completed successfully"
    else
        PIPELINE_EXIT_CODE=$?
        log_error "Pipeline failed with exit code: $PIPELINE_EXIT_CODE"
    fi
    
    log "=========================================="
    log "PIPELINE COMPLETED (Exit Code: $PIPELINE_EXIT_CODE)"
    log "=========================================="
    
    # Clean up BAM files to save space (keep consensus, VCF, logs)
    if [[ $PIPELINE_EXIT_CODE -eq 0 ]]; then
        log "Cleaning up BAM files to save storage space..."
        BAM_DIR="$OUTDIR/bam"
        if [[ -d "$BAM_DIR" ]]; then
            BAM_COUNT=$(find "$BAM_DIR" -name "*.bam" 2>/dev/null | wc -l)
            if [[ $BAM_COUNT -gt 0 ]]; then
                SAVED_SPACE=$(du -sh "$BAM_DIR" 2>/dev/null | cut -f1)
                find "$BAM_DIR" -name "*.bam" -delete 2>/dev/null || true
                find "$BAM_DIR" -name "*.bai" -delete 2>/dev/null || true
                rmdir "$BAM_DIR" 2>/dev/null || true
                log_success "Cleaned up $BAM_COUNT BAM files (saved ~$SAVED_SPACE)"
            fi
        fi
    fi
    
    # Google Drive upload if enabled and available
    if [[ $PIPELINE_EXIT_CODE -eq 0 ]] && [[ "${ENABLE_GDRIVE:-false}" == "true" ]]; then
        if check_gdrive_available; then
            log "=========================================="
            log "STARTING GOOGLE DRIVE UPLOAD"
            log "=========================================="
            
            # Check if we should auto-upload or prompt
            if [[ "${AUTO_UPLOAD:-false}" == "true" ]]; then
                log "Auto-uploading to Google Drive..."
                "$SCRIPTS_DIR/gdrive_upload.sh" "$OUTDIR" --auto
            else
                log "Google Drive upload available. Run manually:"
                log "  $SCRIPTS_DIR/gdrive_upload.sh $OUTDIR"
            fi
        else
            log "Google Drive upload requested but gdrive_upload.sh not available"
        fi
    fi
    
    # Final summary
    log "=========================================="
    log "FINAL SUMMARY"
    log "=========================================="
    log "Pipeline Exit Code: $PIPELINE_EXIT_CODE"
    log "Results Location: $OUTDIR"
    log "Essential outputs preserved: consensus, VCF, logs, depth analysis"
    if [[ $PIPELINE_EXIT_CODE -eq 0 ]]; then
        log_success "All $TOTAL_SRRS SRRs processed successfully!"
    else
        log_error "Pipeline failed. Check logs for details."
    fi
    log "=========================================="
    
    return $PIPELINE_EXIT_CODE
}

# Run pipeline in background or foreground
if [[ "$BACKGROUND" == "true" ]]; then
    log "Running pipeline in background..."
    log "Log file: $LOG_FILE"
    log "Monitor progress with: tail -f $LOG_FILE"
    
    # Run in background with comprehensive logging
    {
        run_pipeline
    } > "$LOG_FILE" 2>&1 &
    
    PID=$!
    log "Background process started with PID: $PID"
    log "Check if running with: ps -p $PID"
    log "Kill if needed with: kill $PID"
    log "Job submitted successfully!"
    
    exit 0
else
    # Run in foreground
    run_pipeline
    exit $?
fi
