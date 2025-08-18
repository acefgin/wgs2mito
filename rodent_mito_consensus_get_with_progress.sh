#!/usr/bin/env bash
# Remove strict error handling for the main script - we'll handle errors manually
set -uo pipefail

OUTDIR="mito_results"
REF="reference_mt.fasta"
ERROR_LOG="$OUTDIR/processing_errors.log"
SUCCESS_LOG="$OUTDIR/processing_success.log"

# Initialize counters
declare -i TOTAL_PROCESSED=0
declare -i SUCCESSFUL=0
declare -i FAILED=0
declare -a FAILED_SRRS=()
declare -a SUCCESSFUL_SRRS=()

# Create output directories
mkdir -p "$OUTDIR"/{bam,vcf,consensus}

# Initialize log files
echo "Processing started at $(date)" > "$ERROR_LOG"
echo "Processing started at $(date)" > "$SUCCESS_LOG"

# Error handling functions
log_error() {
    local srr="$1"
    local step="$2"
    local error_msg="$3"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "[$timestamp] ERROR: $srr - $step: $error_msg" | tee -a "$ERROR_LOG"
}

log_success() {
    local srr="$1"
    local step="$2"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    echo "[$timestamp] SUCCESS: $srr - $step" >> "$SUCCESS_LOG"
}

cleanup_failed_srr() {
    local srr="$1"
    echo "  Cleaning up partial files for $srr..."
    rm -f "$OUTDIR/bam/${srr}_mito.unsorted.bam"
    rm -f "$OUTDIR/bam/${srr}_mito.bam"
    rm -f "$OUTDIR/bam/${srr}_mito.bam.bai"
    rm -f "$OUTDIR/vcf/${srr}.vcf.gz"
    rm -f "$OUTDIR/vcf/${srr}.vcf.gz.tbi"
    rm -f "$OUTDIR/consensus/${srr}_consensus.fasta"
}

# Safe command execution with error handling
safe_execute() {
    local description="$1"
    shift
    echo "  $description..."
    if "$@"; then
        return 0
    else
        local exit_code=$?
        echo "  FAILED: $description (exit code: $exit_code)"
        return $exit_code
    fi
}

# Index reference once (with error handling)
if ! safe_execute "Indexing reference genome" samtools faidx "$REF"; then
    echo "FATAL: Could not index reference genome. Exiting."
    exit 1
fi

# Create a copy of reference with chrM name for alignment compatibility
if ! safe_execute "Creating chrM reference copy" sed 's/>NC_005089.1/>chrM/' "$REF"; then
    echo "FATAL: Could not create chrM reference. Exiting."
    exit 1
fi > "$OUTDIR/reference_chrM.fasta"

if ! safe_execute "Indexing chrM reference" samtools faidx "$OUTDIR/reference_chrM.fasta"; then
    echo "FATAL: Could not index chrM reference. Exiting."
    exit 1
fi

# Function to monitor file growth with enhanced error detection
monitor_progress() {
    local file="$1"
    local pid="$2"
    local description="$3"
    
    echo "  Monitoring progress for: $description"
    echo "  You can watch progress with: watch -n 5 'ls -lh $file 2>/dev/null || echo \"File not found yet\"'"
    
    local last_size=0
    local stall_count=0
    local process_exit_code=0
    
    while kill -0 "$pid" 2>/dev/null; do
        if [[ -f "$file" ]]; then
            local current_size=$(stat -f%z "$file" 2>/dev/null || stat -c%s "$file" 2>/dev/null || echo "0")
            local human_size=$(ls -lh "$file" 2>/dev/null | awk '{print $5}' || echo "0")
            
            if [[ "$current_size" -gt "$last_size" ]]; then
                echo "    Progress: $human_size (growing...)"
                last_size="$current_size"
                stall_count=0
            else
                ((stall_count++))
                if [[ "$stall_count" -gt 12 ]]; then  # 60 seconds of no growth
                    echo "    Warning: No file growth for 60 seconds, but process still running..."
                    echo "    Current size: $human_size"
                    echo "    This might indicate a stalled process..."
                fi
            fi
        else
            echo "    Waiting for output file to appear..."
        fi
        sleep 5
    done
    
    # Check if process completed successfully
    wait "$pid"
    process_exit_code=$?
    
    if [[ -f "$file" ]]; then
        local final_size=$(ls -lh "$file" 2>/dev/null | awk '{print $5}' || echo "unknown")
        echo "    Final size: $final_size"
    fi
    
    # Return the process exit code so caller can handle errors
    return $process_exit_code
}

while read -r SRR; do
  ((TOTAL_PROCESSED++))
  echo ">>> Processing $SRR (${TOTAL_PROCESSED}/${TOTAL_PROCESSED})"

  # Initialize success flag for this SRR
  SRR_SUCCESS=true
  
  # Skip empty lines and comments
  [[ -z "$SRR" || "$SRR" =~ ^#.*$ ]] && continue

  # 1. Grab only mito reads, then sort & index BAM
  echo "  Extracting mitochondrial reads..."
  echo "  This may take several minutes for large datasets..."
  
  # Start sam-dump in background and monitor it
  if ! (sam-dump --aligned-region chrM "$SRR" | samtools view -b - > "$OUTDIR/bam/${SRR}_mito.unsorted.bam") &
  then
    log_error "$SRR" "sam-dump setup" "Failed to start sam-dump process"
    SRR_SUCCESS=false
  else
    SAM_PID=$!
    
    # Monitor progress and check for process failure
    if ! monitor_progress "$OUTDIR/bam/${SRR}_mito.unsorted.bam" "$SAM_PID" "sam-dump extraction"; then
      log_error "$SRR" "sam-dump chrM" "sam-dump process failed with exit code $?"
      SRR_SUCCESS=false
    else
      # Check if we got any reads
      if ! READ_COUNT=$(samtools view -c "$OUTDIR/bam/${SRR}_mito.unsorted.bam" 2>/dev/null); then
        log_error "$SRR" "read count" "Failed to count reads in BAM file"
        SRR_SUCCESS=false
      else
        echo "  Extracted $READ_COUNT reads"
        
        if [ "$READ_COUNT" -eq 0 ]; then
          echo "  No chrM reads found, trying MT..."
          if ! (sam-dump --aligned-region MT "$SRR" | samtools view -b - > "$OUTDIR/bam/${SRR}_mito.unsorted.bam") &
          then
            log_error "$SRR" "sam-dump MT setup" "Failed to start sam-dump process for MT region"
            SRR_SUCCESS=false
          else
            SAM_PID=$!
            if ! monitor_progress "$OUTDIR/bam/${SRR}_mito.unsorted.bam" "$SAM_PID" "sam-dump extraction (MT)"; then
              log_error "$SRR" "sam-dump MT" "sam-dump process failed for MT region with exit code $?"
              SRR_SUCCESS=false
            else
              if ! READ_COUNT=$(samtools view -c "$OUTDIR/bam/${SRR}_mito.unsorted.bam" 2>/dev/null); then
                log_error "$SRR" "MT read count" "Failed to count reads in MT BAM file"
                SRR_SUCCESS=false
              else
                echo "  Extracted $READ_COUNT reads with MT"
              fi
            fi
          fi
        fi
      fi
    fi
  fi
  
  # Skip if we still have no reads or if extraction failed
  if [[ "$SRR_SUCCESS" == false ]] || [[ "${READ_COUNT:-0}" -eq 0 ]]; then
    if [[ "${READ_COUNT:-0}" -eq 0 ]]; then
      log_error "$SRR" "no reads" "No mitochondrial reads found in either chrM or MT regions"
    fi
    echo "  WARNING: Skipping $SRR due to extraction failure or no mitochondrial reads"
    cleanup_failed_srr "$SRR"
    FAILED_SRRS+=("$SRR")
    ((FAILED++))
    continue
  fi
  
  # 2. Sort BAM file
  if ! safe_execute "Sorting BAM file" samtools sort -o "$OUTDIR/bam/${SRR}_mito.bam" "$OUTDIR/bam/${SRR}_mito.unsorted.bam"; then
    log_error "$SRR" "sort BAM" "Failed to sort BAM file"
    SRR_SUCCESS=false
  else
    rm -f "$OUTDIR/bam/${SRR}_mito.unsorted.bam"
    
    if ! safe_execute "Indexing BAM file" samtools index "$OUTDIR/bam/${SRR}_mito.bam"; then
      log_error "$SRR" "index BAM" "Failed to index BAM file"
      SRR_SUCCESS=false
    else
      echo "  Final BAM contains $READ_COUNT reads"
    fi
  fi

  # Skip variant calling if BAM processing failed
  if [[ "$SRR_SUCCESS" == false ]]; then
    echo "  WARNING: Skipping $SRR due to BAM processing failure"
    cleanup_failed_srr "$SRR"
    FAILED_SRRS+=("$SRR")
    ((FAILED++))
    continue
  fi

  # 3. Call variants (haploid mito), bgzip + tabix index VCF
  if ! safe_execute "Calling variants with mpileup" \
    sh -c "bcftools mpileup -f '$OUTDIR/reference_chrM.fasta' '$OUTDIR/bam/${SRR}_mito.bam' | \
           bcftools call -m --ploidy 1 -Oz -o '$OUTDIR/vcf/${SRR}.vcf.gz'"; then
    log_error "$SRR" "variant calling" "Failed to call variants"
    SRR_SUCCESS=false
  else
    if ! safe_execute "Indexing VCF file" bcftools index -t "$OUTDIR/vcf/${SRR}.vcf.gz"; then
      log_error "$SRR" "index VCF" "Failed to index VCF file"
      SRR_SUCCESS=false
    fi
  fi

  # Skip consensus building if variant calling failed
  if [[ "$SRR_SUCCESS" == false ]]; then
    echo "  WARNING: Skipping $SRR due to variant calling failure"
    cleanup_failed_srr "$SRR"
    FAILED_SRRS+=("$SRR")
    ((FAILED++))
    continue
  fi

  # 4. Build consensus FASTA using the chrM reference, then rename to include SRR code and reference
  if ! safe_execute "Building consensus sequence" \
    sh -c "bcftools consensus -f '$OUTDIR/reference_chrM.fasta' '$OUTDIR/vcf/${SRR}.vcf.gz' | \
           sed 's/>chrM/>$SRR NC_005089.1 Mus musculus mitochondrion, consensus/' > '$OUTDIR/consensus/${SRR}_consensus.fasta'"; then
    log_error "$SRR" "consensus building" "Failed to build consensus sequence"
    SRR_SUCCESS=false
  else
    # Show some stats
    if VARIANT_COUNT=$(bcftools view -H "$OUTDIR/vcf/${SRR}.vcf.gz" 2>/dev/null | wc -l); then
      echo "  Found $VARIANT_COUNT variants"
    else
      echo "  Warning: Could not count variants, but consensus was built"
    fi
  fi

  # Final status for this SRR
  if [[ "$SRR_SUCCESS" == true ]]; then
    echo ">>> Successfully completed $SRR"
    log_success "$SRR" "complete pipeline"
    SUCCESSFUL_SRRS+=("$SRR")
    ((SUCCESSFUL++))
  else
    echo ">>> Failed to complete $SRR"
    cleanup_failed_srr "$SRR"
    FAILED_SRRS+=("$SRR")
    ((FAILED++))
  fi
  
  echo "  Progress: $SUCCESSFUL successful, $FAILED failed out of $TOTAL_PROCESSED processed"
  echo ""
done < "${1:-srr_list.txt}"

# Generate final summary report
echo "=================================================="
echo "BATCH PROCESSING COMPLETE"
echo "=================================================="
echo "Total SRR entries processed: $TOTAL_PROCESSED"
echo "Successfully completed: $SUCCESSFUL"
echo "Failed: $FAILED"
echo ""

if [[ ${#SUCCESSFUL_SRRS[@]} -gt 0 ]]; then
    echo "Successfully processed SRRs:"
    printf "  %s\n" "${SUCCESSFUL_SRRS[@]}"
    echo ""
fi

if [[ ${#FAILED_SRRS[@]} -gt 0 ]]; then
    echo "Failed SRRs:"
    printf "  %s\n" "${FAILED_SRRS[@]}"
    echo ""
    echo "Check error log for details: $ERROR_LOG"
fi

echo "All results saved in: $OUTDIR"
echo "Processing logs:"
echo "  Success log: $SUCCESS_LOG"
echo "  Error log: $ERROR_LOG"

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
