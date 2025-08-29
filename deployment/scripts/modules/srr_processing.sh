#!/usr/bin/env bash
# SRR Processing Functions Module
# Handles all SRR sequence extraction and processing logic
#
# ESSENTIAL FUNCTIONS FOR seqGet_aws.sh PIPELINE:
# - extract_mito_with_sam_dump(): Simple sam-dump extraction (from seqGet.sh)
# - extract_mito_with_fastq(): Main dispatcher function for alignment modes
# - extract_mito_adaptive_streaming(): Advanced pipeline with auto-detection + realignment
# - extract_mito_with_minimap2_streaming(): Direct streaming alignment
# - extract_mito_original_fastq(): Fallback alignment-free mode
# - detect_mito_contigs(): Auto-detection for adaptive mode
# - process_aligned_srr() / process_nonaligned_srr(): Main processing functions
# - process_bam_to_consensus(): Common post-processing

# Function to auto-detect mitochondrial contigs from cached SAM header
# Returns list of candidate mitochondrial contig names with read counts
# Compatible with sam-dump v3.2.1
detect_mito_contigs() {
    local srr="$1"
    local verbose="${2:-false}"
    
    if [[ "$verbose" == "true" ]]; then
        echo "  Auto-detecting mitochondrial contigs in $srr..."
    fi
    
    # Check if cached header is available from check_sra_alignments
    local cache_var="HEADER_CACHE_${srr//-/_}"
    local header_cache="${!cache_var}"
    local candidates
    
    if [[ -n "$header_cache" && -f "$header_cache" ]]; then
        if [[ "$verbose" == "true" ]]; then
            echo "  Using cached header from alignment check..."
        fi
        
        # Get candidate mito contigs from cached header by name or by length window (14k-20k bp)
        candidates=$(grep '^@SQ' "$header_cache" | awk '
            {
                sn=""; ln="";
                for(i=1;i<=NF;i++){
                    if($i ~ /^SN:/) sn=substr($i,4);
                    if($i ~ /^LN:/) ln=substr($i,4);
                }
                if (tolower(sn) ~ /(^mt$|^chrm$|^chrmt$|mito|mitochond|mtdna|^nc_012920|^refseq_mt)/ || (ln >= 14000 && ln <= 20000)) {
                    print sn
                }
            }' | sort -u)
    else
        # Fallback: Check if sam-dump is available for direct header extraction
        local sam_dump_available="${TOOL_sam_dump_AVAILABLE:-false}"
        if [[ "$sam_dump_available" != "true" ]] || ! command -v sam-dump >/dev/null 2>&1; then
            if [[ "$verbose" == "true" ]]; then
                echo "  No cached header and sam-dump not available for contig detection"
            fi
            return 1
        fi
        
        if [[ "$verbose" == "true" ]]; then
            echo "  No cached header available, performing direct header extraction..."
        fi
        
        # Construct S3 path for AWS Open Data Registry access
        SRR_PREFIX="${srr:0:6}"
        S3_PATH="s3://sra-pub-run-odp/sra/$SRR_PREFIX/$srr"
        
        # Try S3 path first for header extraction
        local header_source="$S3_PATH"
        
        # Get candidate mito contigs from header by name or by length window (14k-20k bp)
        # Use --header option with reduced timeout and fewer lines for efficiency
        candidates=$(timeout 120 sam-dump --header "$header_source" 2>/dev/null | head -50 | grep '^@SQ' | awk '
            {
                sn=""; ln="";
                for(i=1;i<=NF;i++){
                    if($i ~ /^SN:/) sn=substr($i,4);
                    if($i ~ /^LN:/) ln=substr($i,4);
                }
                if (tolower(sn) ~ /(^mt$|^chrm$|^chrmt$|mito|mitochond|mtdna|^nc_012920|^refseq_mt)/ || (ln >= 14000 && ln <= 20000)) {
                    print sn
                }
            }' | sort -u)
        
        # Fallback to direct SRR access if S3 fails
        if [[ -z "$candidates" ]]; then
            if [[ "$verbose" == "true" ]]; then
                echo "  Fallback to direct SRR access for header..."
            fi
            header_source="$srr"
            candidates=$(timeout 120 sam-dump --header "$header_source" 2>/dev/null | head -50 | grep '^@SQ' | awk '
                {
                    sn=""; ln="";
                    for(i=1;i<=NF;i++){
                        if($i ~ /^SN:/) sn=substr($i,4);
                        if($i ~ /^LN:/) ln=substr($i,4);
                    }
                    if (tolower(sn) ~ /(^mt$|^chrm$|^chrmt$|mito|mitochond|mtdna|^nc_012920|^refseq_mt)/ || (ln >= 14000 && ln <= 20000)) {
                        print sn
                    }
                }' | sort -u)
        fi
    fi
    
    if [[ -z "$candidates" ]]; then
        if [[ "$verbose" == "true" ]]; then
            echo "  No mitochondrial-like contigs found in header (by name/length)"
        fi
        return 1
    fi
    
    if [[ "$verbose" == "true" ]]; then
        echo "  Found candidate mito contigs: $(echo $candidates | tr '\n' ' ')"
    fi
    
    # For each candidate, count aligned reads to verify it has data
    local verified_contigs=""
    local max_count=0
    local best_contig=""
    
    for contig in $candidates; do
        if [[ "$verbose" == "true" ]]; then
            echo "    Checking contig: $contig"
        fi
        
        # Count non-header SAM lines from the mito region (quick check)
        local count
        count=$(timeout 120 sam-dump --aligned-region "$contig" "$header_source" 2>/dev/null | \
                awk 'substr($0,1,1)!="@"{c++} END{print c+0}' | head -1)
        
        if [[ "${count:-0}" -gt 0 ]]; then
            verified_contigs="$verified_contigs $contig"
            if [[ "$verbose" == "true" ]]; then
                echo "    ✓ $contig: $count reads"
            fi
            
            # Track the contig with most reads
            if [[ "${count:-0}" -gt "$max_count" ]]; then
                max_count="$count"
                best_contig="$contig"
            fi
        elif [[ "$verbose" == "true" ]]; then
            echo "    ✗ $contig: 0 reads"
        fi
    done
    
    if [[ -n "$verified_contigs" ]]; then
        # Return the best contig (most reads) as primary choice
        echo "$best_contig"
        return 0
    else
        if [[ "$verbose" == "true" ]]; then
            echo "  No verified mitochondrial contigs with aligned reads found"
        fi
        return 1
    fi
}



# DEPRECATED: Legacy sam-dump extraction function
# This functionality is now integrated into process_one_srr
extract_mito_with_sam_dump() {
    echo "WARNING: Legacy function extract_mito_with_sam_dump called. Use process_one_srr instead."
    return 1
}


# DEPRECATED: Legacy minimap2 streaming function
# This functionality is now integrated into process_one_srr
extract_mito_with_minimap2_streaming() {
    echo "WARNING: Legacy function extract_mito_with_minimap2_streaming called. Use process_one_srr instead."
        return 1
}

# DEPRECATED: Legacy adaptive streaming function
# This functionality is now integrated into process_one_srr
extract_mito_adaptive_streaming() {
    echo "WARNING: Legacy function extract_mito_adaptive_streaming called. Use process_one_srr instead."
        return 1
}

# DEPRECATED: Legacy original FASTQ function
# This functionality is now integrated into process_one_srr
extract_mito_original_fastq() {
    echo "WARNING: Legacy function extract_mito_original_fastq called. Use process_one_srr instead."
        return 1
}

# DEPRECATED: Legacy main extraction dispatcher
# This functionality is now integrated into process_one_srr
extract_mito_with_fastq() {
    echo "WARNING: Legacy function extract_mito_with_fastq called. Use process_one_srr instead."
                    return 1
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

# DEPRECATED: Legacy aligned processing function
# This function has been replaced by the unified process_one_srr function
process_aligned_srr() {
    echo "ERROR: Legacy function process_aligned_srr called. Use process_one_srr instead."
    echo "  SRR: $1, switching to unified processing..."
    process_one_srr "$1" "$THREADS_PER_JOB" "aligned"
}

# DEPRECATED: Legacy non-aligned processing function
# This function has been replaced by the unified process_one_srr function
process_nonaligned_srr() {
    echo "ERROR: Legacy function process_nonaligned_srr called. Use process_one_srr instead."
    echo "  SRR: $1, switching to unified processing..."
    process_one_srr "$1" "$THREADS_PER_JOB" "nonaligned"
}

###========================
### ROBUST PER-SRR WORKER (Based on Reference Pattern)
###========================

# Main per-SRR processing function following the robust reference pattern
# IMPROVEMENTS (for large files like 50GB WGS):
# - Proper header detection to match actual SRA reference names
# - Removed timeout constraints for large file processing
# - Convert SAM to BAM before sorting for efficiency
# - Use threading and memory limits (2G) for sorting operations
# - Optional quality filtering (MAPQ >= 1) for mtDNA work
# - Better error handling without suppressing stderr during validation
# - Proper cleanup of temporary files and directories
process_one_srr() {
    local SRR="$1"
  local THREADS="${2:-$THREADS_PER_JOB}"
  local is_aligned="${3:-auto}"  # "aligned", "nonaligned", or "auto"

  # Create safe per-job temp directory
  local JOBDIR="$TMPDIR/${SRR}_$$"
  local OUTPFX="$OUTDIR/${SRR}"
  mkdir -p "$JOBDIR"
  trap 'rm -rf "$JOBDIR"' EXIT

  echo "[${SRR}] ====== START ======"
  echo "[${SRR}] Job temp dir: $JOBDIR"
  echo "[${SRR}] Threads: $THREADS"
  echo "[${SRR}] Processing type: $is_aligned"
  echo "[${SRR}] SRA Cache: $SRA_CACHE"
  echo "[${SRR}] Output prefix: $OUTPFX"
  echo "[${SRR}] DEBUG: Starting timestamp: $(date)"

  # Disk space is checked at batch level, skip per-SRR checks for efficiency
  # require_free_gb "$MIN_FREE_GB"  # Commented out - done at pipeline level

  # 0) prefetch (metadata only for mitochondrial analysis)
  echo "[${SRR}] DEBUG: Step 0 - Starting prefetch phase at $(date)"
  update_job_status "STEP" "prefetch"
  update_job_status "PROGRESS_PCT" "5"
  echo "[${SRR}] Checking SRA accessibility and prefetching metadata..."
  echo "[${SRR}] DEBUG: Running prefetch with max-size 1G"
  
  # For mitochondrial analysis, we use streaming access for large files
  # First try with a small max-size to get metadata only
  local prefetch_output
  if prefetch_output=$(retry "$MAX_RETRIES" prefetch -O "$SRA_CACHE" --max-size 1G "$SRR" 2>&1); then
    echo "[${SRR}] Prefetch completed successfully"
    echo "[${SRR}] DEBUG: Prefetch output: $prefetch_output"
  else
    echo "[${SRR}] Large file detected - using streaming access without full prefetch"
    echo "[${SRR}] This is normal for large sequencing datasets"
    echo "[${SRR}] DEBUG: Prefetch failed with: $prefetch_output"
    # Ensure SRA cache directory exists for the SRR
    mkdir -p "$SRA_CACHE/$SRR"
  fi
  
  echo "[${SRR}] DEBUG: SRA cache contents:"
  ls -la "$SRA_CACHE/$SRR" 2>/dev/null || echo "[${SRR}] DEBUG: No SRA cache directory found"
  echo "[${SRR}] DEBUG: Step 0 complete at $(date)"

  # 1) FAST PATH: try detected mt contig names from header cache, with fallback to common names
  echo "[${SRR}] DEBUG: Step 1 - Starting fast path phase at $(date)"
  update_job_status "STEP" "fast-path-detection"
  update_job_status "PROGRESS_PCT" "15"
  local MT_HIT=""
  local MT_REGIONS=()
  
  # First, try to get the actual mitochondrial contig name from header cache
  if detected_mito_regions=$(detect_mito_contigs "$SRR" true 2>/dev/null); then
    echo "[${SRR}] DEBUG: Detected mitochondrial contigs from header: $detected_mito_regions"
    # Convert to array
    read -ra MT_REGIONS <<< "$detected_mito_regions"
  fi
  
  # Fallback to common names if detection failed
  if [[ ${#MT_REGIONS[@]} -eq 0 ]]; then
    echo "[${SRR}] DEBUG: No mitochondrial contigs detected, using common fallback names"
    MT_REGIONS=("chrM" "MT" "M" "chrMT" "mitochondrion_genome" "NC_012920.1")
  fi
  
  if [[ "$FAST_PATH_ONLY" != "1" || "$is_aligned" == "aligned" ]]; then
    update_job_status "STEP" "sam-dump-extraction"
    update_job_status "PROGRESS_PCT" "25"
    echo "[${SRR}] Trying fast-path with sam-dump --aligned-region..."
    echo "[${SRR}] DEBUG: Testing ${#MT_REGIONS[@]} mitochondrial regions: ${MT_REGIONS[*]}"
    
    for R in "${MT_REGIONS[@]}"; do
      echo "[${SRR}] DEBUG: Trying region: $R at $(date)"
      
      # Try with local cache first, then fall back to streaming access
      local sra_source="$SRA_CACHE/$SRR"
      if [[ ! -f "$sra_source" && ! -d "$sra_source" ]]; then
        sra_source="$SRR"  # Use SRR ID directly for streaming access
        echo "[${SRR}] DEBUG: Using streaming access for $sra_source"
      else
        echo "[${SRR}] DEBUG: Using cached source: $sra_source"
      fi
      
      echo "[${SRR}] DEBUG: Running sam-dump command (no timeout for large files)"
      # Remove timeout for large files (50GB+) and improve error handling
      # Convert SAM to BAM before sorting for efficiency, use threading and memory limits
      local sam_cmd="sam-dump --primary --header --aligned-region \"$R\" \"$sra_source\""
      local sort_cmd="samtools view -b - | samtools sort -@ \"$THREADS\" -n -m 2G -T \"$JOBDIR/tmp.sort.${R}\" -o \"$JOBDIR/mt.name.bam\""
      
      echo "[${SRR}] DEBUG: Executing: $sam_cmd | $sort_cmd"
      if eval "$sam_cmd" 2>&1 | eval "$sort_cmd" 2>&1; then
        echo "[${SRR}] DEBUG: sam-dump and sorting completed, checking read count"
        
        # Check if we actually got reads
        local read_count
        read_count=$(samtools view -c "$JOBDIR/mt.name.bam" 2>/dev/null || echo "0")
        echo "[${SRR}] DEBUG: Region $R produced $read_count reads"
        
        if [[ "$read_count" -gt 0 ]]; then
          MT_HIT="$R"
          echo "[${SRR}] Fast-path ✓ via aligned-region: $MT_HIT ($read_count reads)"
          echo "[${SRR}] DEBUG: Fast path successful, breaking loop"
          break
        else
          echo "[${SRR}] DEBUG: Region $R produced no reads, continuing"
          # Clean up empty BAM file
          rm -f "$JOBDIR/mt.name.bam"
        fi
      else
        echo "[${SRR}] DEBUG: sam-dump failed for region $R (this may be normal if region doesn't exist)"
        # Clean up any partial files
        rm -f "$JOBDIR/mt.name.bam"
      fi
    done
  else
    echo "[${SRR}] DEBUG: Skipping fast path (FAST_PATH_ONLY=$FAST_PATH_ONLY, is_aligned=$is_aligned)"
  fi
  
  echo "[${SRR}] DEBUG: Step 1 complete at $(date), MT_HIT='$MT_HIT'"

  # Select reference for realignment
  echo "[${SRR}] DEBUG: Step 2 - Starting reference selection at $(date)"
  update_job_status "STEP" "reference-selection"
  update_job_status "PROGRESS_PCT" "35"
  local subspecies_ref
  subspecies_ref=$(select_subspecies_reference "$SRR")
  echo "[${SRR}] DEBUG: Selected reference: $subspecies_ref"
  
  if [[ ! -f "$subspecies_ref" ]]; then
    echo "[${SRR}] Warning: Subspecies reference not found: $subspecies_ref"
    subspecies_ref="$REF"
    echo "[${SRR}] DEBUG: Falling back to default reference: $subspecies_ref"
  fi
  echo "[${SRR}] Using reference: $(basename "$subspecies_ref")"
  echo "[${SRR}] DEBUG: Step 2 complete at $(date)"

  # Use pre-indexed doubled reference (created during initialization)
  local REF2="${subspecies_ref%.fasta}.doubled.fasta"
  if [[ ! -f "$REF2" ]]; then
    echo "[${SRR}] Warning: Doubled reference not found, creating on-demand: $REF2"
    cat "$subspecies_ref" "$subspecies_ref" > "$REF2"
    # Index if minimap2 is available (should already be done during setup)
    if command -v minimap2 >/dev/null 2>&1; then
      minimap2 -d "${REF2}.mmi" "$REF2" 2>/dev/null || echo "[${SRR}] Warning: Failed to index doubled reference"
    fi
  fi

  # 2) Process reads based on fast-path result
  echo "[${SRR}] DEBUG: Step 3 - Processing reads based on fast-path result at $(date)"
  update_job_status "STEP" "reads-processing"
  update_job_status "PROGRESS_PCT" "45"
  if [[ -n "$MT_HIT" ]]; then
    echo "[${SRR}] Fast-path success → converting to FASTQ for realignment"
    echo "[${SRR}] DEBUG: Converting BAM to FASTQ files"
    
    # Optional quality filtering for mtDNA work (keep reasonably mapped reads)
    local filtered_bam="$JOBDIR/mt.name.bam"
    if [[ "${QUALITY_FILTER:-1}" == "1" ]]; then
      echo "[${SRR}] DEBUG: Applying quality filter (MAPQ >= 1)"
      local temp_filtered="$JOBDIR/mt.filtered.bam"
      if samtools view -b -q 1 "$JOBDIR/mt.name.bam" > "$temp_filtered" 2>/dev/null; then
        local filtered_count
        filtered_count=$(samtools view -c "$temp_filtered" 2>/dev/null || echo "0")
        if [[ "$filtered_count" -gt 0 ]]; then
          filtered_bam="$temp_filtered"
          echo "[${SRR}] DEBUG: Quality filtering kept $filtered_count reads"
        else
          echo "[${SRR}] DEBUG: Quality filtering removed all reads, using original BAM"
          rm -f "$temp_filtered"
        fi
      else
        echo "[${SRR}] DEBUG: Quality filtering failed, using original BAM"
      fi
    fi
    
    # Export mt reads to FASTQ with proper read name preservation
    if ! samtools fastq -1 "$JOBDIR/R1.fq" -2 "$JOBDIR/R2.fq" -s "$JOBDIR/S.fq" \
      -0 /dev/null -N "$filtered_bam"; then
      echo "[${SRR}] Warning: Failed to extract FASTQ from fast-path BAM"
      echo "[${SRR}] DEBUG: samtools fastq failed, clearing MT_HIT"
      MT_HIT=""  # Clear hit to trigger fallback
    else
      echo "[${SRR}] DEBUG: FASTQ extraction successful"
      ls -la "$JOBDIR"/*.fq 2>/dev/null || echo "[${SRR}] DEBUG: No FASTQ files found"
      
      # Clean up temporary filtered BAM if used
      [[ "$filtered_bam" != "$JOBDIR/mt.name.bam" ]] && rm -f "$filtered_bam"
    fi
  fi

  if [[ -z "$MT_HIT" ]] && [[ "$FAST_PATH_ONLY" != "1" ]]; then
    update_job_status "STEP" "fasterq-dump-fallback"
    update_job_status "PROGRESS_PCT" "55"
    echo "[${SRR}] Fast-path miss → fallback to fasterq-dump"
    echo "[${SRR}] DEBUG: Starting fasterq-dump fallback at $(date)"
    # Note: Disk space checked at pipeline level for efficiency
    # Use appropriate source for fasterq-dump (local cache or streaming)
    local sra_source="$SRA_CACHE/$SRR"
    if [[ ! -f "$sra_source" && ! -d "$sra_source" ]]; then
      sra_source="$SRR"  # Use SRR ID directly for streaming access
      echo "[${SRR}] Using streaming access for fasterq-dump"
    fi
    echo "[${SRR}] DEBUG: fasterq-dump source: $sra_source"
    echo "[${SRR}] DEBUG: Running fasterq-dump with $THREADS threads"
    if ! retry "$MAX_RETRIES" fasterq-dump --split-files --threads "$THREADS" -t "$FASTERQ_TEMP_DIR" -O "$JOBDIR" "$sra_source"; then
      echo "[${SRR}] Failed to extract FASTQ after $MAX_RETRIES attempts"
      echo "[${SRR}] DEBUG: fasterq-dump failed at $(date)"
      echo "[${SRR}] DEBUG: ERROR EXIT - fasterq-dump failure"
        return 1
    fi
    echo "[${SRR}] DEBUG: fasterq-dump completed successfully"
    # standard names from fasterq-dump
    [[ -f "$JOBDIR/${SRR}_1.fastq" ]] && mv "$JOBDIR/${SRR}_1.fastq" "$JOBDIR/R1.fq" 2>/dev/null || true
    [[ -f "$JOBDIR/${SRR}_2.fastq" ]] && mv "$JOBDIR/${SRR}_2.fastq" "$JOBDIR/R2.fq" 2>/dev/null || true
    [[ -f "$JOBDIR/${SRR}.fastq" ]] && mv "$JOBDIR/${SRR}.fastq" "$JOBDIR/R1.fq" 2>/dev/null || true
  elif [[ -z "$MT_HIT" ]] && [[ "$FAST_PATH_ONLY" == "1" ]]; then
    echo "[${SRR}] Fast-path only mode and no mt region found. Skipping."
    echo "[${SRR}] DEBUG: Early exit - fast path only with no MT hit at $(date)"
    return 0
  fi

  # 3) minimap2 realignment to doubled ref to avoid edge issues
  local RG="@RG\tID:${SRR}\tSM:${SRR}\tPL:ILLUMINA"
  local BAM="$JOBDIR/map.sorted.bam"
  local mt_region
  local adjusted_ref="$REF2"
  
  # Adjust reference sequence naming to match the detected SRA naming convention
  if [[ ${#MT_REGIONS[@]} -gt 0 ]] && [[ "${MT_REGIONS[0]}" != "chrM" ]]; then
    local detected_name="${MT_REGIONS[0]}"
    echo "[${SRR}] DEBUG: Adjusting reference naming from chrM to match SRA convention: $detected_name"
    
    # Create adjusted reference with matching sequence name
    adjusted_ref="$JOBDIR/adjusted_ref.fasta"
    sed "s/^>.*/>$detected_name/" "$REF2" > "$adjusted_ref"
    mt_region="$detected_name"
  else
    mt_region=$(get_mt_region_name "$subspecies_ref")
  fi

  echo "[${SRR}] DEBUG: Step 4 - Starting alignment at $(date)"
  update_job_status "STEP" "alignment"
  update_job_status "PROGRESS_PCT" "70"
  echo "[${SRR}] Realigning to subspecies reference (target region: $mt_region)..."
  echo "[${SRR}] DEBUG: Reference file: $adjusted_ref"
  echo "[${SRR}] DEBUG: Reference index: ${adjusted_ref}.mmi"
  echo "[${SRR}] DEBUG: BAM output: $BAM"
  echo "[${SRR}] DEBUG: Checking reference files:"
  ls -la "$REF2" "${REF2}.mmi" 2>/dev/null || echo "[${SRR}] DEBUG: Reference files missing"
  
  # Create index for adjusted reference if needed
  if [[ "$adjusted_ref" != "$REF2" ]]; then
    echo "[${SRR}] DEBUG: Creating index for adjusted reference..."
    minimap2 -d "${adjusted_ref}.mmi" "$adjusted_ref" 2>/dev/null || {
      echo "[${SRR}] ERROR: Failed to create index for adjusted reference"
      return 1
    }
  fi
  
    if [[ -s "$JOBDIR/R1.fq" && -s "$JOBDIR/R2.fq" ]]; then
    echo "[${SRR}] DEBUG: Paired-end alignment with R1.fq and R2.fq"
    echo "[${SRR}] DEBUG: Running minimap2 + samtools sort pipeline with memory limits"
    
    # Create temp directory for sorting
    local sort_tmpdir="$JOBDIR/sort_tmp"
    mkdir -p "$sort_tmpdir"
    
    # Paired-end alignment with error capture and more permissive parameters for cross-reference alignment
    echo "[${SRR}] DEBUG: Running minimap2 with permissive parameters for potential cross-reference alignment"
    if ! minimap2 -t "$THREADS" -ax sr --secondary=no --MD -R "$RG" -k 15 -w 10 "${adjusted_ref}.mmi" "$JOBDIR/R1.fq" "$JOBDIR/R2.fq" 2>&1 | \
       samtools sort -@ "$THREADS" -m 2G -T "$sort_tmpdir/sort" -o "$BAM" 2>&1; then
      echo "[${SRR}] Paired-end alignment failed with permissive parameters"
      echo "[${SRR}] DEBUG: Trying alternative alignment strategy with even more relaxed parameters"
      
      # Try with very permissive parameters for cross-reference alignment
      if ! minimap2 -t "$THREADS" -ax sr --secondary=no -k 12 -w 8 -A 1 -B 2 -O 2 -E 1 "${adjusted_ref}.mmi" "$JOBDIR/R1.fq" "$JOBDIR/R2.fq" 2>&1 | \
           samtools sort -@ "$THREADS" -m 2G -T "$sort_tmpdir/sort_alt" -o "$BAM" 2>&1; then
        echo "[${SRR}] Both standard and permissive alignments failed"
        echo "[${SRR}] DEBUG: Cross-reference alignment not possible"
        echo "[${SRR}] DEBUG: ERROR EXIT - alignment failure"
        rm -rf "$sort_tmpdir"
        return 1
      else
        echo "[${SRR}] DEBUG: Alternative alignment strategy succeeded"
      fi
    fi
    echo "[${SRR}] DEBUG: Paired-end alignment completed successfully"
    rm -rf "$sort_tmpdir"
  elif [[ -s "$JOBDIR/R1.fq" ]]; then
    echo "[${SRR}] DEBUG: Single-end alignment with R1.fq"
    # Create temp directory for sorting
    local sort_tmpdir="$JOBDIR/sort_tmp"
    mkdir -p "$sort_tmpdir"
    
    # Single-end alignment with memory limits and error capture
    if ! minimap2 -t "$THREADS" -ax sr --secondary=no --MD -R "$RG" "${adjusted_ref}.mmi" "$JOBDIR/R1.fq" 2>&1 | \
       samtools sort -@ "$THREADS" -m 2G -T "$sort_tmpdir/sort" -o "$BAM" 2>&1; then
      echo "[${SRR}] Single-end alignment failed"
      rm -rf "$sort_tmpdir"
      return 1
    fi
    echo "[${SRR}] DEBUG: Single-end alignment completed successfully"
    rm -rf "$sort_tmpdir"
  else
    echo "[${SRR}] No reads produced; skipping."
    echo "[${SRR}] DEBUG: Early exit - no reads produced at $(date)"
    echo "[${SRR}] DEBUG: R1.fq exists: $(test -f "$JOBDIR/R1.fq" && echo "yes" || echo "no")"
    echo "[${SRR}] DEBUG: R2.fq exists: $(test -f "$JOBDIR/R2.fq" && echo "yes" || echo "no")"
    return 0
  fi
  
  if ! samtools index "$BAM"; then
    echo "[${SRR}] Failed to index BAM"
    return 1
  fi

  # Get read count
  local read_count
  read_count=$(samtools view -c "$BAM" 2>/dev/null || echo "0")
  echo "[${SRR}] Alignment complete: $read_count total reads"

  # 4) optional duplicate removal
  if [[ "$MARKDUP" == "1" ]]; then
    echo "[${SRR}] Marking/removing duplicates..."
    if samtools markdup -r "$BAM" "$JOBDIR/map.dedup.bam" && samtools index "$JOBDIR/map.dedup.bam"; then
      BAM="$JOBDIR/map.dedup.bam"
      local dedup_count
      dedup_count=$(samtools view -c "$BAM" 2>/dev/null || echo "0")
      echo "[${SRR}] After deduplication: $dedup_count reads"
    else
      echo "[${SRR}] Warning: Duplicate marking failed, using original BAM"
    fi
  fi

  # 5) call + consensus (against single-length ref)
  update_job_status "STEP" "consensus-calling"
  update_job_status "PROGRESS_PCT" "85"
  if [[ "$CALL_CONSENSUS" == "1" ]]; then
    echo "[${SRR}] Calling variants and generating consensus..."
    if samtools mpileup -aa -A -d 0 -Q 0 -f "$subspecies_ref" "$BAM" 2>/dev/null | \
       bcftools call -mv -Oz -o "$JOBDIR/mt.vcf.gz" 2>/dev/null && \
       bcftools index -t "$JOBDIR/mt.vcf.gz" 2>/dev/null && \
       bcftools norm -f "$subspecies_ref" -Oz -o "$JOBDIR/mt.norm.vcf.gz" "$JOBDIR/mt.vcf.gz" 2>/dev/null && \
       bcftools index -t "$JOBDIR/mt.norm.vcf.gz" 2>/dev/null && \
       bcftools consensus -f "$subspecies_ref" "$JOBDIR/mt.norm.vcf.gz" > "$JOBDIR/mt.consensus.fasta" 2>/dev/null; then
      echo "[${SRR}] Consensus calling completed"
    else
      echo "[${SRR}] Warning: Consensus calling failed"
    fi
  fi

  # 6) move deliverables
  echo "[${SRR}] Moving results to output directory..."
  mkdir -p "$OUTDIR/bam" "$OUTDIR/mito_fasta"
  
  # Core BAM file (required)
  if [[ -f "$BAM" ]]; then
    cp "$BAM" "$OUTDIR/bam/${SRR}_mito.bam"
    cp "$BAM.bai" "$OUTDIR/bam/${SRR}_mito.bam.bai"
  fi
  
  # Optional files (if consensus calling was enabled)
  [[ -f "$JOBDIR/mt.norm.vcf.gz" ]] && cp "$JOBDIR/mt.norm.vcf.gz" "$OUTDIR/bam/" || true
  [[ -f "$JOBDIR/mt.norm.vcf.gz.tbi" ]] && cp "$JOBDIR/mt.norm.vcf.gz.tbi" "$OUTDIR/bam/" || true
  [[ -f "$JOBDIR/mt.consensus.fasta" ]] && cp "$JOBDIR/mt.consensus.fasta" "$OUTDIR/mito_fasta/${SRR}_consensus.fasta" || true

  # Extract FASTA sequences from BAM with consistent naming
  update_job_status "STEP" "finalizing"
  update_job_status "PROGRESS_PCT" "95"
  if [[ -f "$OUTDIR/bam/${SRR}_mito.bam" ]]; then
    samtools fasta "$OUTDIR/bam/${SRR}_mito.bam" | sed "s/^>/>${SRR}_/" > "$OUTDIR/mito_fasta/${SRR}_mito_sequences.fasta"
    local seq_count
    seq_count=$(grep -c "^>" "$OUTDIR/mito_fasta/${SRR}_mito_sequences.fasta" 2>/dev/null || echo "0")
    echo "[${SRR}] Extracted $seq_count sequences to FASTA"
  fi

  # Compress leftover fastqs to save space (optional, in background)
  [[ -f "$JOBDIR/R1.fq" ]] && gzip -f "$JOBDIR/R1.fq" &
  [[ -f "$JOBDIR/R2.fq" ]] && gzip -f "$JOBDIR/R2.fq" &
  wait 2>/dev/null || true

  echo "[${SRR}] DEBUG: Step 6 - Finalizing at $(date)"
  echo "[${SRR}] DEBUG: Final job directory contents:"
  ls -la "$JOBDIR" 2>/dev/null || echo "[${SRR}] DEBUG: Cannot list job directory"
  
  echo "[${SRR}] DEBUG: Final output files:"
  ls -la "$OUTPFX"* 2>/dev/null || echo "[${SRR}] DEBUG: No output files found with prefix $OUTPFX"
  
  echo "[${SRR}] DEBUG: Success timestamp: $(date)"
  echo "[${SRR}] ✓ DONE"
  return 0
}

# Export functions for use in other modules and parallel processing
export -f detect_mito_contigs
export -f extract_mito_with_sam_dump
export -f extract_mito_with_minimap2_streaming
export -f extract_mito_adaptive_streaming
export -f extract_mito_original_fastq
export -f extract_mito_with_fastq
export -f process_bam_to_consensus
export -f process_aligned_srr
export -f process_nonaligned_srr
export -f process_one_srr
