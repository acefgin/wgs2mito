#!/bin/bash
# Background runner script for MT pipeline with BAM cleanup and Google Drive upload
# Features:
# - Runs MT pipeline in background with comprehensive logging
# - Automatically cleans up BAM files after successful completion to save space
# - Uploads essential results to Google Drive (consensus, logs, VCF, depth analysis)
# - Preserves all important outputs while removing large intermediate files

# Get script directory for relative paths
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Source Google Drive upload functions
if [[ -f "$SCRIPT_DIR/gdrive_upload.sh" ]]; then
    source "$SCRIPT_DIR/gdrive_upload.sh"
    echo "✓ Google Drive upload functions loaded"
else
    echo "WARNING: gdrive_upload.sh not found - Google Drive upload will be disabled"
    GDRIVE_AVAILABLE=false
fi

# Get current timestamp
TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
LOG_FILE="mt_batch_${TIMESTAMP}.log"

echo "Starting MT Pipeline in background..."
echo "Log file: $LOG_FILE"
echo "Process will continue even if you close this terminal."
echo ""

# Extract output directory from arguments for later use
OUTDIR=""
for arg in "$@"; do
    if [[ -d "$arg" ]] || [[ "$arg" =~ ^[^-] ]] && [[ "$OUTDIR" == "" ]]; then
        # This is likely the output directory (third argument typically)
        if [[ "$arg" != *.txt ]] && [[ "$arg" != *.fasta ]] && [[ "$arg" != *.fa ]]; then
            OUTDIR="$arg"
        fi
    fi
done

# If we couldn't determine OUTDIR from args, try to parse them properly
if [[ -z "$OUTDIR" ]] && [[ $# -ge 3 ]]; then
    # Arguments are typically: srr_list.txt mt_ref.fasta outdir [options...]
    OUTDIR="$3"
fi

echo "Detected output directory: $OUTDIR"

# Create a wrapper script that will handle the upload after completion
WRAPPER_SCRIPT="/tmp/mt_pipeline_wrapper_${TIMESTAMP}.sh"
cat > "$WRAPPER_SCRIPT" << 'EOF'
#!/bin/bash

# Store the arguments and script directory
SCRIPT_DIR="$1"
shift
OUTDIR_ARG="$1"
shift
GDRIVE_AVAILABLE="$1"
shift

# Run the main pipeline
echo "=========================================="
echo "STARTING MITOCHONDRIAL PIPELINE"
echo "=========================================="
"$SCRIPT_DIR/run_mt_batch.sh" "$@"
PIPELINE_EXIT_CODE=$?

echo ""
echo "=========================================="
echo "PIPELINE COMPLETED (Exit Code: $PIPELINE_EXIT_CODE)"
echo "=========================================="

# Wait for run_summary.tsv to be fully written (important for parallel jobs)
if [[ $PIPELINE_EXIT_CODE -eq 0 ]]; then
    echo "Ensuring run_summary.tsv is complete..."
    SUMMARY_FILE="$OUTDIR_ARG/run_summary.tsv"
    
    # Wait up to 30 seconds for the summary file to exist and stabilize
    for i in {1..30}; do
        if [[ -f "$SUMMARY_FILE" ]]; then
            # Check if file size is stable (no writes happening)
            size1=$(stat -c%s "$SUMMARY_FILE" 2>/dev/null || echo "0")
            sleep 2
            size2=$(stat -c%s "$SUMMARY_FILE" 2>/dev/null || echo "0")
            
            if [[ "$size1" == "$size2" ]] && [[ "$size1" -gt 0 ]]; then
                SUMMARY_LINES=$(wc -l < "$SUMMARY_FILE" 2>/dev/null || echo "0")
                echo "✓ run_summary.tsv is complete with $SUMMARY_LINES lines"
                break
            else
                echo "  Waiting for summary file to stabilize... (attempt $i/30)"
                sleep 1
            fi
        else
            echo "  Waiting for run_summary.tsv to be created... (attempt $i/30)"
            sleep 1
        fi
    done
    
    # Final check
    if [[ ! -f "$SUMMARY_FILE" ]] || [[ ! -s "$SUMMARY_FILE" ]]; then
        echo "⚠ WARNING: run_summary.tsv is missing or empty after pipeline completion"
        echo "  This may indicate an issue with the batch processing"
        echo "  Proceeding with cleanup anyway..."
    fi
fi

# Clean up BAM files to save space after successful pipeline completion
if [[ $PIPELINE_EXIT_CODE -eq 0 ]]; then
    echo ""
    echo "=========================================="
    echo "CLEANING UP BAM FILES TO SAVE SPACE"
    echo "=========================================="
    
    # Clean up BAM files from the output directory
    BAM_DIR="$OUTDIR_ARG/bam"
    if [[ -d "$BAM_DIR" ]]; then
        echo "Scanning for BAM files in: $BAM_DIR"
        
        # Count and report BAM files before cleanup
        BAM_COUNT=$(find "$BAM_DIR" -name "*.bam" -o -name "*.bai" | wc -l)
        if [[ $BAM_COUNT -gt 0 ]]; then
            BAM_SIZE=$(du -sh "$BAM_DIR" 2>/dev/null | cut -f1 || echo "unknown")
            echo "Found $BAM_COUNT BAM/index files consuming $BAM_SIZE of storage"
            
            # List files to be removed (for logging)
            echo "Files to be cleaned up:"
            find "$BAM_DIR" -name "*.bam" -o -name "*.bai" | while read -r file; do
                file_size=$(du -h "$file" 2>/dev/null | cut -f1 || echo "?")
                echo "  - $(basename "$file") ($file_size)"
            done
            
            # Remove BAM and index files
            echo "Removing BAM files and indexes..."
            find "$BAM_DIR" -name "*.bam" -delete 2>/dev/null || true
            find "$BAM_DIR" -name "*.bai" -delete 2>/dev/null || true
            
            # Remove empty BAM directory if it exists
            if [[ -d "$BAM_DIR" ]] && [[ -z "$(ls -A "$BAM_DIR" 2>/dev/null)" ]]; then
                rmdir "$BAM_DIR" 2>/dev/null || true
                echo "Removed empty BAM directory"
            fi
            
            echo "✓ BAM cleanup completed - freed $BAM_SIZE of storage"
        else
            echo "No BAM files found to clean up"
        fi
    else
        echo "No BAM directory found at: $BAM_DIR"
    fi
    
    echo "=========================================="
    echo "BAM CLEANUP COMPLETED"
    echo "=========================================="
fi

# If pipeline succeeded and Google Drive is available, upload results
if [[ $PIPELINE_EXIT_CODE -eq 0 ]] && [[ "$GDRIVE_AVAILABLE" != "false" ]]; then
    echo ""
    echo "=========================================="
    echo "STARTING GOOGLE DRIVE UPLOAD"
    echo "=========================================="
    
    # Source the gdrive functions again in this subprocess
    if [[ -f "$SCRIPT_DIR/gdrive_upload.sh" ]]; then
        source "$SCRIPT_DIR/gdrive_upload.sh"
        
        # Set up required variables for Google Drive upload
        export ENABLE_GOOGLE_DRIVE="true"
        export AUTO_UPLOAD_GDRIVE="true"  # Auto-upload without prompting
        export GDRIVE_SCRIPT_PATH="$SCRIPT_DIR/../deployment/scripts/upload_to_gdrive.sh"
        export GDRIVE_PARENT_FOLDER="1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5"
        export GDRIVE_SHARED_DRIVE="true"
        
        # Create upload directory structure
        UPLOAD_DIR="/tmp/mt_pipeline_upload_$(date +%Y%m%d_%H%M%S)"
        mkdir -p "$UPLOAD_DIR"
        
        echo "Preparing files for upload..."
        echo "Source directory: $OUTDIR_ARG"
        echo "Upload staging directory: $UPLOAD_DIR"
        
        # Copy consensus folder if it exists
        if [[ -d "$OUTDIR_ARG/consensus" ]] && [[ -n "$(ls -A "$OUTDIR_ARG/consensus" 2>/dev/null)" ]]; then
            echo "✓ Copying consensus folder..."
            cp -r "$OUTDIR_ARG/consensus" "$UPLOAD_DIR/"
            CONSENSUS_COUNT=$(find "$UPLOAD_DIR/consensus" -name "*.fasta" -o -name "*.fa" | wc -l)
            echo "  Found $CONSENSUS_COUNT consensus files"
        else
            echo "⚠ No consensus folder found or empty"
        fi
        
        # Copy logs folder if it exists  
        if [[ -d "$OUTDIR_ARG/logs" ]] && [[ -n "$(ls -A "$OUTDIR_ARG/logs" 2>/dev/null)" ]]; then
            echo "✓ Copying logs folder..."
            cp -r "$OUTDIR_ARG/logs" "$UPLOAD_DIR/"
            LOG_COUNT=$(find "$UPLOAD_DIR/logs" -type f | wc -l)
            echo "  Found $LOG_COUNT log files"
        else
            echo "⚠ No logs folder found or empty"
        fi
        
        # Copy run_summary.tsv if it exists
        if [[ -f "$OUTDIR_ARG/run_summary.tsv" ]]; then
            echo "✓ Copying run_summary.tsv..."
            cp "$OUTDIR_ARG/run_summary.tsv" "$UPLOAD_DIR/"
            SUMMARY_LINES=$(wc -l < "$OUTDIR_ARG/run_summary.tsv")
            SUMMARY_SIZE=$(du -h "$OUTDIR_ARG/run_summary.tsv" | cut -f1)
            echo "  Summary contains $SUMMARY_LINES lines ($SUMMARY_SIZE)"
            
            # Show a preview of the summary (first few lines)
            if [[ $SUMMARY_LINES -gt 1 ]]; then
                echo "  Preview of summary data:"
                head -n 3 "$OUTDIR_ARG/run_summary.tsv" | while IFS=$'\t' read -r line; do
                    echo "    $line"
                done
                if [[ $SUMMARY_LINES -gt 3 ]]; then
                    echo "    ... and $((SUMMARY_LINES - 3)) more entries"
                fi
            fi
        else
            echo "⚠ No run_summary.tsv found for upload"
            echo "  This indicates the batch processing may not have completed properly"
            echo "  Check the pipeline logs for potential issues"
        fi
        
        # Copy depth TSV files if they exist
        DEPTH_FILES=($(find "$OUTDIR_ARG" -maxdepth 1 -name "*.depth.tsv" -type f 2>/dev/null))
        if [[ ${#DEPTH_FILES[@]} -gt 0 ]]; then
            echo "✓ Copying ${#DEPTH_FILES[@]} depth analysis files..."
            for depth_file in "${DEPTH_FILES[@]}"; do
                cp "$depth_file" "$UPLOAD_DIR/"
            done
            echo "  Copied depth files: ${DEPTH_FILES[*]##*/}"
        else
            echo "⚠ No depth.tsv files found"
        fi
        
        # Copy VCF files (compressed) if they exist - these contain variant information
        VCF_FILES=($(find "$OUTDIR_ARG/vcf" -name "*.vcf.gz" -type f 2>/dev/null))
        if [[ ${#VCF_FILES[@]} -gt 0 ]]; then
            echo "✓ Copying ${#VCF_FILES[@]} VCF variant files..."
            mkdir -p "$UPLOAD_DIR/vcf"
            for vcf_file in "${VCF_FILES[@]}"; do
                cp "$vcf_file" "$UPLOAD_DIR/vcf/"
                # Also copy index files if they exist
                if [[ -f "${vcf_file}.tbi" ]]; then
                    cp "${vcf_file}.tbi" "$UPLOAD_DIR/vcf/"
                fi
            done
            echo "  Copied VCF files: ${VCF_FILES[*]##*/}"
        else
            echo "⚠ No VCF files found"
        fi
        
        # Check if we have anything to upload
        UPLOAD_COUNT=$(find "$UPLOAD_DIR" -type f | wc -l)
        if [[ $UPLOAD_COUNT -gt 0 ]]; then
            echo ""
            echo "Uploading $UPLOAD_COUNT files to Google Drive..."
            
            # Use the upload function (modified to work with our structure)
            if [[ -x "$GDRIVE_SCRIPT_PATH" ]]; then
                echo "Executing: $GDRIVE_SCRIPT_PATH $UPLOAD_DIR --parent $GDRIVE_PARENT_FOLDER --shared-drive"
                "$GDRIVE_SCRIPT_PATH" "$UPLOAD_DIR" --parent "$GDRIVE_PARENT_FOLDER" --shared-drive
                UPLOAD_EXIT_CODE=$?
                
                if [[ $UPLOAD_EXIT_CODE -eq 0 ]]; then
                    echo "✓ Google Drive upload completed successfully!"
                else
                    echo "✗ Google Drive upload failed (exit code: $UPLOAD_EXIT_CODE)"
                fi
            else
                echo "✗ Google Drive upload script not found or not executable: $GDRIVE_SCRIPT_PATH"
                UPLOAD_EXIT_CODE=1
            fi
        else
            echo "⚠ No files found to upload"
            UPLOAD_EXIT_CODE=0
        fi
        
        # Cleanup staging directory
        echo "Cleaning up staging directory..."
        rm -rf "$UPLOAD_DIR"
        
    else
        echo "✗ Could not source gdrive_upload.sh functions"
        UPLOAD_EXIT_CODE=1
    fi
    
    echo "=========================================="
    echo "GOOGLE DRIVE UPLOAD COMPLETED"
    echo "=========================================="
    
else
    if [[ $PIPELINE_EXIT_CODE -ne 0 ]]; then
        echo "⚠ Skipping Google Drive upload due to pipeline failure"
    elif [[ "$GDRIVE_AVAILABLE" == "false" ]]; then
        echo "⚠ Skipping Google Drive upload (not available)"
    fi
    UPLOAD_EXIT_CODE=0
fi

echo ""
echo "=========================================="
echo "FINAL SUMMARY"
echo "=========================================="
echo "Pipeline Exit Code: $PIPELINE_EXIT_CODE"
if [[ $PIPELINE_EXIT_CODE -eq 0 ]]; then
    echo "BAM Cleanup: ✓ Completed (space saved)"
    
    # Report on summary file status
    SUMMARY_FILE="$OUTDIR_ARG/run_summary.tsv"
    if [[ -f "$SUMMARY_FILE" ]] && [[ -s "$SUMMARY_FILE" ]]; then
        FINAL_SUMMARY_LINES=$(wc -l < "$SUMMARY_FILE" 2>/dev/null || echo "0")
        echo "Summary File: ✓ Complete ($FINAL_SUMMARY_LINES lines)"
    else
        echo "Summary File: ⚠ Missing or empty"
    fi
fi
if [[ "$GDRIVE_AVAILABLE" != "false" ]]; then
    echo "Upload Exit Code: $UPLOAD_EXIT_CODE"
fi
echo "Results Location: $OUTDIR_ARG"
echo "Note: BAM files have been cleaned up to save storage space"
echo "Essential outputs preserved: consensus, logs, VCF, depth analysis, summary"
echo "=========================================="

# Exit with pipeline code (upload failure shouldn't fail the whole job)
exit $PIPELINE_EXIT_CODE
EOF

chmod +x "$WRAPPER_SCRIPT"

# Run with nohup and comprehensive logging
echo "Running pipeline with Google Drive upload integration..."
nohup bash "$WRAPPER_SCRIPT" "$SCRIPT_DIR" "$OUTDIR" "${GDRIVE_AVAILABLE:-true}" "$@" > "$LOG_FILE" 2>&1 &

# Get the process ID
PID=$!
echo "Background process started with PID: $PID"
echo "Monitor progress with: tail -f $LOG_FILE"
echo "Check if running with: ps -p $PID"
echo "Kill if needed with: kill $PID"
echo ""
echo "Pipeline will automatically upload results to Google Drive upon completion"
echo "Job submitted successfully!"
