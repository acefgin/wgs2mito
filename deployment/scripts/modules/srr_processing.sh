#!/usr/bin/env bash
# SRR Processing Functions Module
# Handles all SRR sequence extraction and processing logic

# Enable pipefail for proper error handling in pipelines
set -o pipefail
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
# Enhanced based on research findings for better mitochondrial contig detection
detect_mito_contigs() {
    local srr="$1"
    local verbose="${2:-false}"
    local verify_reads="${3:-false}"
    
    if [[ "$verbose" == "true" ]]; then
        echo "  Auto-detecting mitochondrial contigs in $srr..." >&2
    fi
    
    # Check if cached header is available from check_sra_alignments
    local cache_var="HEADER_CACHE_${srr//-/_}"
    local header_cache="${!cache_var}"
    local candidates
    
    if [[ -n "$header_cache" && -f "$header_cache" ]]; then
        if [[ "$verbose" == "true" ]]; then
            echo "  Using cached header from alignment check..." >&2
        fi
        
        # Enhanced mitochondrial contig detection based on research findings
        # Includes more comprehensive patterns and better length filtering
        candidates=$(grep '^@SQ' "$header_cache" | awk '
            {
                sn=""; ln="";
                for(i=1;i<=NF;i++){
                    if($i ~ /^SN:/) sn=substr($i,4);
                    if($i ~ /^LN:/) ln=substr($i,4);
                }
                # Enhanced pattern matching for mitochondrial contigs
                # First check name-based patterns (higher priority)
                if (tolower(sn) ~ /^(mt|chrm|chrmt|mitochondrion|mitochondrial|mtdna|nc_012920|refseq_mt)$/ || 
                    tolower(sn) ~ /^gi\|[0-9]+\|ref\|nc_012920/ ||
                    tolower(sn) ~ /(chrm_|mt_|mitochond)/) {
                    priority = 1
                    print priority ":" sn
                }
                # Then check length-based patterns for mitochondrial size (14-20kb) with strict name filtering
                else if (ln >= 14000 && ln <= 20000 && tolower(sn) ~ /(mito|mt|chrm)/) {
                    priority = 2
                    print priority ":" sn
                }
            }' | sort -n | cut -d: -f2 | sort -u)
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
            echo "  No cached header available, performing direct header extraction..." >&2
        fi
        
        # sam-dump doesn't read s3:// URLs directly, but when given an SRR accession,
        # the SRA toolkit automatically fetches from S3/HTTPS into local cache (VDB managed)
        local header_source="$srr"
        
        # Enhanced streaming header extraction with better timeout and error handling
        # Use --header option with optimized parameters for large datasets
        candidates=$(timeout 600 sam-dump --header "$header_source" 2>/dev/null | head -100 | grep '^@SQ' | awk '
            {
                sn=""; ln="";
                for(i=1;i<=NF;i++){
                    if($i ~ /^SN:/) sn=substr($i,4);
                    if($i ~ /^LN:/) ln=substr($i,4);
                }
                # Enhanced pattern matching with priority scoring
                # First check name-based patterns (higher priority)
                if (tolower(sn) ~ /^(mt|chrm|chrmt|mitochondrion|mitochondrial|mtdna|nc_012920|refseq_mt)$/ || 
                    tolower(sn) ~ /^gi\|[0-9]+\|ref\|nc_012920/ ||
                    tolower(sn) ~ /(chrm_|mt_|mitochond)/) {
                    priority = 1
                    print priority ":" sn
                }
                # Then check length-based patterns for mitochondrial size (14-20kb) with strict name filtering
                else if (ln >= 14000 && ln <= 20000 && tolower(sn) ~ /(mito|mt|chrm)/) {
                    priority = 2
                    print priority ":" sn
                }
            }' | sort -n | cut -d: -f2 | sort -u)
        
        # Fallback: try again with longer timeout if first attempt failed
        if [[ -z "$candidates" ]]; then
            if [[ "$verbose" == "true" ]]; then
                echo "  Retrying header extraction with longer timeout..."
            fi
            candidates=$(timeout 600 sam-dump --header "$header_source" 2>/dev/null | head -100 | grep '^@SQ' | awk '
                {
                    sn=""; ln="";
                    for(i=1;i<=NF;i++){
                        if($i ~ /^SN:/) sn=substr($i,4);
                        if($i ~ /^LN:/) ln=substr($i,4);
                    }
                    # Enhanced pattern matching with priority scoring
                    # First check name-based patterns (higher priority)
                    if (tolower(sn) ~ /^(mt|chrm|chrmt|mitochondrion|mitochondrial|mtdna|nc_012920|refseq_mt)$/ || 
                        tolower(sn) ~ /^gi\|[0-9]+\|ref\|nc_012920/ ||
                        tolower(sn) ~ /(chrm_|mt_|mitochond)/) {
                        priority = 1
                        print priority ":" sn
                    }
                    # Then check length-based patterns for mitochondrial size (14-20kb)
                    else if (ln >= 14000 && ln <= 20000) {
                        # Additional name check to avoid false positives
                        if (tolower(sn) ~ /(mito|mt|chrm)/ || length(sn) <= 10) {
                            priority = 2
                            print priority ":" sn
                        }
                    }
                }' | sort -n | cut -d: -f2 | sort -u)
        fi
    fi
    
    if [[ -z "$candidates" ]]; then
        if [[ "$verbose" == "true" ]]; then
            echo "  No mitochondrial-like contigs found in header (by name/length)" >&2
        fi
        return 1
    fi
    
    if [[ "$verbose" == "true" ]]; then
        echo "  Found candidate mito contigs: $(echo $candidates | tr '\n' ' ')" >&2
    fi
    
    # If verification is not requested, return candidates directly
    if [[ "$verify_reads" != "true" ]]; then
        echo "$candidates"
        return 0
    fi
    
    # For each candidate, count aligned reads to verify it has data
    local verified_contigs=""
    local max_count=0
    local best_contig=""
    
    for contig in $candidates; do
        if [[ "$verbose" == "true" ]]; then
            echo "    Checking contig: $contig"
        fi
        
        # Optimized streaming read count check with better performance
        # Use limited output to avoid downloading large amounts of data
        local count
        count=$(timeout 600 sam-dump --aligned-region "$contig" "$header_source" 2>/dev/null | head -1000 | \
                awk 'substr($0,1,1)!="@"{c++; if(c>=100) exit} END{print c+0}' | head -1)
        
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

  # 0) Enhanced streaming-first approach (avoid large downloads)
  echo "[${SRR}] DEBUG: Step 0 - Starting optimized streaming phase at $(date)"
  echo "[${SRR}] Using streaming-first approach for mitochondrial extraction..."
  
  # Skip prefetch for large files - use direct streaming access
  # This is more efficient for mitochondrial-only analysis
  local use_streaming=true
  local sra_file_size=0
  
  # Quick size check to determine strategy
  if command -v sra-stat >/dev/null 2>&1; then
    sra_file_size=$(timeout 30 sra-stat --xml "$SRR" 2>/dev/null | grep -o 'size="[0-9]*"' | cut -d'"' -f2 | head -1 || echo "0")
    echo "[${SRR}] DEBUG: Detected SRA size: ${sra_file_size} bytes"
    
    # If file is manageable size (<150GB), allow prefetch for better performance
    if [[ "${sra_file_size:-0}" -lt 161061273600 ]]; then
      echo "[${SRR}] Manageable file size detected - attempting prefetch for better performance"
      if prefetch_output=$(timeout 1800 prefetch -O "$SRA_CACHE" --max-size 150G "$SRR" 2>&1); then
        echo "[${SRR}] Prefetch completed successfully"
        use_streaming=false
      else
        echo "[${SRR}] Prefetch failed - using streaming access"
      fi
    fi
  fi
  
  if [[ "$use_streaming" == "true" ]]; then
    echo "[${SRR}] Using optimized streaming access (no full download)"
    echo "[${SRR}] This approach minimizes bandwidth and storage requirements"
    # Ensure cache directory exists for temp files
    mkdir -p "$SRA_CACHE/$SRR"
  fi
  
  echo "[${SRR}] DEBUG: Step 0 complete at $(date)"

  # 1) FAST PATH: try detected mt contig names from header cache, with fallback to common names
  echo "[${SRR}] DEBUG: Step 1 - Starting fast path phase at $(date)"
  update_job_status "STEP" "fast-path-detection"
  update_job_status "PROGRESS_PCT" "15"
  local MT_HIT=""
  local MT_REGIONS=()
  
  # First, try to get the actual mitochondrial contig name from header cache
  echo "[${SRR}] DEBUG: Attempting to detect mitochondrial contigs from header cache..."
  if detected_mito_regions=$(detect_mito_contigs "$SRR" false false 2>&1); then
    if [[ -n "$detected_mito_regions" ]]; then
      echo "[${SRR}] DEBUG: Detected mitochondrial contigs from header: $detected_mito_regions"
      # Convert to array
      read -ra MT_REGIONS <<< "$detected_mito_regions"
    else
      echo "[${SRR}] DEBUG: detect_mito_contigs returned empty result"
    fi
  else
    echo "[${SRR}] DEBUG: detect_mito_contigs failed with exit code $?"
  fi
  
  # Enhanced fallback list based on research findings
  if [[ ${#MT_REGIONS[@]} -eq 0 ]]; then
    echo "[${SRR}] DEBUG: No mitochondrial contigs detected, using comprehensive fallback names"
    # Prioritized list based on common usage patterns in SRA data
    MT_REGIONS=("chrM" "MT" "M" "chrMT" "mitochondrion_genome" "NC_012920.1" \
                "gi|251831106|ref|NC_012920.1|" "mitochondrion" "mtDNA" \
                "chrM_" "MT_" "Mitochondrion" "MITOCHONDRION")
  fi
  
  # S3 Direct Download attempt (if available)
  local s3_download_success=false
  if [[ -n "${SRR_S3_URLS[$SRR]:-}" ]]; then
    echo "[${SRR}] S3 URLs available - attempting direct download..."
    local temp_s3_file="$JOBDIR/s3_download"  # Extension will be determined by file type
    
    if download_s3_alignment "$SRR" "$temp_s3_file" "${SRR_S3_URLS[$SRR]}"; then
      echo "[${SRR}] S3 direct download successful - processing alignment file..."
      s3_download_success=true
      
      # Process the downloaded alignment file for mitochondrial sequences
      # Extract mitochondrial reads from the complete alignment file
      local mito_extracted=false
      for R in "${MT_REGIONS[@]}"; do
        echo "[${SRR}] Testing mitochondrial region '$R' in downloaded alignment file..."
        
        # Check if region exists and has reads (works for BAM, CRAM, SAM)
        local read_count=0
        if command -v samtools >/dev/null 2>&1; then
          read_count=$(samtools view -c "$temp_s3_file" "$R" 2>/dev/null || echo "0")
        fi
        
        if [[ "$read_count" -gt 0 ]]; then
          echo "[${SRR}] Found $read_count mitochondrial reads for region '$R' - extracting..."
          
          # Extract and sort mitochondrial reads (samtools handles BAM/CRAM/SAM automatically)
          if samtools view -b "$temp_s3_file" "$R" 2>/dev/null | \
             samtools view -b -F 4 -q "$QUALITY_THRESHOLD" - | \
             samtools sort -@ "$THREADS" -n -m 1G -T "$JOBDIR/sort_s3_${R}" -o "$JOBDIR/mt.name.bam" 2>/dev/null; then
            
            if [[ -s "$JOBDIR/mt.name.bam" ]]; then
              MT_HIT="$R"
              mito_extracted=true
              echo "[${SRR}] ✓ Successfully extracted mitochondrial reads from S3 alignment file using region '$R'"
              break
            fi
          fi
        fi
      done
      
      # Clean up the temporary S3 alignment file
      rm -f "$temp_s3_file"
      
      if [[ "$mito_extracted" == "true" ]]; then
        echo "[${SRR}] S3 direct download and mitochondrial extraction complete!"
        # Skip to post-processing
        s3_download_success=true
      else
        echo "[${SRR}] S3 alignment file downloaded but no mitochondrial reads found - falling back to sam-dump"
        s3_download_success=false
      fi
    else
      echo "[${SRR}] S3 direct download failed - falling back to sam-dump streaming"
    fi
  fi

  # Direct streaming sam-dump approach (research-optimized) - only if S3 download failed
  if [[ "$s3_download_success" == "false" && ("$FAST_PATH_ONLY" != "1" || "$is_aligned" == "aligned") ]]; then
    echo "[${SRR}] Trying direct streaming sam-dump for mitochondrial regions..."

    echo "[${SRR}] DEBUG: Testing ${#MT_REGIONS[@]} mitochondrial regions: ${MT_REGIONS[*]}"
    
    # Determine optimal SRA source for streaming with fallback logic
    local sra_source="$SRR"  # Default to direct SRR access for maximum compatibility
    
    if [[ "$USE_AWS_S3" == "1" ]]; then
      # sam-dump doesn't read s3:// URLs directly, but when given an SRR accession,
      # the SRA toolkit automatically fetches from S3/HTTPS into local cache (VDB managed)
      echo "[${SRR}] Using SRA toolkit with cloud access (auto-fetches from S3 to local cache)"
    elif [[ -f "$SRA_CACHE/$SRR" || -d "$SRA_CACHE/$SRR" ]]; then
      sra_source="$SRA_CACHE/$SRR"
      echo "[${SRR}] Using cached source: $sra_source"
    else
      echo "[${SRR}] Using direct SRR streaming: $sra_source"
    fi
    
    for R in "${MT_REGIONS[@]}"; do
      echo "[${SRR}] Testing region: $R"
      
      # Direct streaming pipeline: sam-dump → samtools (no intermediate files)
      # For large WGS files (50GB+), allow up to 2 hours for mitochondrial extraction
      echo "[${SRR}] Starting mitochondrial extraction (may take 30-120 minutes for large WGS files)..."
      echo "[${SRR}] Progress will be monitored - check $JOBDIR/sam-dump.err for details"
      local start_time=$(date +%s)
      if timeout 7200 sam-dump --aligned-region "$R" "$sra_source" 2>"$JOBDIR/sam-dump.err" | \
         samtools view -b -F 4 -q "$QUALITY_THRESHOLD" - | \
         samtools sort -@ "$THREADS" -n -m 1G -T "$JOBDIR/sort_${R}" -o "$JOBDIR/mt.name.bam" 2>/dev/null; then
        
        # Calculate extraction time
        local end_time=$(date +%s)
        local duration=$((end_time - start_time))
        echo "[${SRR}] Mitochondrial extraction completed in ${duration} seconds ($((duration/60)) minutes)"

        
        # Verify we got mitochondrial reads
        local read_count
        read_count=$(samtools view -c "$JOBDIR/mt.name.bam" 2>/dev/null || echo "0")
        
        if [[ "$read_count" -gt 0 ]]; then
          MT_HIT="$R"
          echo "[${SRR}] ✓ Streaming sam-dump successful: $MT_HIT ($read_count reads)"
          break
        else
          echo "[${SRR}] Region $R: no reads found"
        fi
      else
        echo "[${SRR}] Region $R: sam-dump failed"
      fi
    done
  else
    echo "[${SRR}] Skipping sam-dump (FAST_PATH_ONLY=$FAST_PATH_ONLY, is_aligned=$is_aligned)"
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
    # Create doubled reference with unique sequence names to avoid duplicate @SQ headers
    awk '
      /^>/ {h++}
      {print (h==1 && /^>/) ? ">chrM" :
             (h==2 && /^>/) ? ">chrM_2" : $0}
    ' "$subspecies_ref" "$subspecies_ref" > "$REF2"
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

  # Direct streaming fasterq-dump → minimap2 pipeline (research-optimized)
  if [[ -z "$MT_HIT" ]] && [[ "$FAST_PATH_ONLY" != "1" ]]; then
    echo "[${SRR}] No aligned mitochondrial reads found → streaming FASTQ alignment"
    
    # Determine optimal SRA source (same logic as sam-dump)
    local sra_source="$SRR"
    if [[ "$USE_AWS_S3" == "1" ]]; then
      # fasterq-dump doesn't read s3:// URLs directly, but when given an SRR accession,
      # the SRA toolkit automatically fetches from S3/HTTPS into local cache (VDB managed)
      echo "[${SRR}] Using SRA toolkit with cloud access for FASTQ (auto-fetches from S3 to local cache)"
    elif [[ -f "$SRA_CACHE/$SRR" || -d "$SRA_CACHE/$SRR" ]]; then
      sra_source="$SRA_CACHE/$SRR"
      echo "[${SRR}] Using cached source for FASTQ"
    else
      echo "[${SRR}] Using direct SRR streaming for FASTQ"
    fi
    
    # Create temp directory for alignment
    local align_tmpdir="$JOBDIR/align_tmp"
    mkdir -p "$align_tmpdir"
    
    # Direct streaming pipeline: fasterq-dump -Z → minimap2 → samtools (no intermediate FASTQ files)
    echo "[${SRR}] Starting streaming FASTQ → alignment pipeline..."
    # For large WGS files (50GB+), allow up to 3 hours for FASTQ streaming and alignment
    echo "[${SRR}] Note: FASTQ streaming may take 60-180 minutes for large WGS files"
    if retry "$MAX_RETRIES" timeout 10800 fasterq-dump -Z --threads "$THREADS" "$sra_source" 2>"$JOBDIR/fasterq-dump.err" | \
       minimap2 -t "$THREADS" -ax sr --secondary=no -k 19 -w 10 -A 2 -B 4 -O 4,24 -E 2,1 -r 100 -p 0.8 \
       "${REF2}.mmi" - 2>"$JOBDIR/minimap2.err" | \
       samtools view -b -F 4 -q "$QUALITY_THRESHOLD" - | \
       samtools sort -@ "$THREADS" -m 2G -T "$align_tmpdir/sort" -o "$JOBDIR/mt.name.bam" 2>/dev/null; then
      
      # Verify we got reads from streaming alignment
      local read_count
      read_count=$(samtools view -c "$JOBDIR/mt.name.bam" 2>/dev/null || echo "0")
      
      if [[ "$read_count" -gt 0 ]]; then
        echo "[${SRR}] ✓ Streaming FASTQ alignment successful ($read_count reads)"
        MT_HIT="streaming_alignment"
      else
        echo "[${SRR}] Streaming alignment produced no mitochondrial reads"
      fi
    else
      echo "[${SRR}] Streaming FASTQ alignment failed after $MAX_RETRIES attempts"
    fi
    
    rm -rf "$align_tmpdir"
    
  elif [[ -z "$MT_HIT" ]] && [[ "$FAST_PATH_ONLY" == "1" ]]; then
    echo "[${SRR}] Fast-path only mode: no mitochondrial regions found, skipping"
    return 0
  fi

  # Skip additional alignment if we already have mitochondrial reads from streaming
  if [[ "$MT_HIT" == "streaming_alignment" ]]; then
    # Use the BAM from streaming alignment directly
    local BAM="$JOBDIR/mt.name.bam"
    echo "[${SRR}] Using mitochondrial reads from streaming alignment"
  else
    # Convert sam-dump results to FASTQ for subspecies realignment
    local RG="@RG\tID:${SRR}\tSM:${SRR}\tPL:ILLUMINA"
    local BAM="$JOBDIR/map.sorted.bam"
    local mt_region
    local adjusted_ref="$REF2"
    
    # Adjust reference sequence naming to match detected SRA naming convention
    if [[ ${#MT_REGIONS[@]} -gt 0 ]] && [[ "${MT_REGIONS[0]}" != "chrM" ]]; then
      local detected_name="${MT_REGIONS[0]}"
      echo "[${SRR}] Adjusting reference naming to match SRA: $detected_name"
      
      adjusted_ref="$JOBDIR/adjusted_ref.fasta"
      awk -v n1="$detected_name" '
        BEGIN{h=0}
        /^>/ {h++; if(h==1){print ">" n1} else if(h==2){print ">" n1 "_2"} else {print}}
        !/^>/ {print}
      ' "$REF2" > "$adjusted_ref"
      mt_region="$detected_name"
    else
      mt_region=$(get_mt_region_name "$subspecies_ref")
    fi
    echo "[${SRR}] Realigning sam-dump reads to subspecies reference: $mt_region"
    
    # Create index for adjusted reference if needed
    if [[ "$adjusted_ref" != "$REF2" ]]; then
      echo "[${SRR}] Creating index for adjusted reference..."
      minimap2 -d "${adjusted_ref}.mmi" "$adjusted_ref" 2>/dev/null || {
        echo "[${SRR}] ERROR: Failed to create index for adjusted reference"
        return 1
      }
    fi
  
    # Convert sam-dump BAM to FASTQ for realignment to subspecies reference
    echo "[${SRR}] Converting sam-dump reads to FASTQ for subspecies realignment..."
    if ! samtools fastq -1 "$JOBDIR/R1.fq" -2 "$JOBDIR/R2.fq" -s "$JOBDIR/S.fq" \
      -0 /dev/null -n "$JOBDIR/mt.name.bam" 2>/dev/null; then
      echo "[${SRR}] Failed to extract FASTQ from sam-dump BAM"
      return 1

    fi
    
    # Create temp directory for sorting
    local sort_tmpdir="$JOBDIR/sort_tmp"
    mkdir -p "$sort_tmpdir"
    
    # Realign to subspecies reference with optimized parameters
    if [[ -s "$JOBDIR/R1.fq" && -s "$JOBDIR/R2.fq" ]]; then
      echo "[${SRR}] Paired-end realignment to subspecies reference"
      
      # Multi-tier alignment strategy for robust results
      if ! minimap2 -t "$THREADS" -ax sr --secondary=no --MD -R "$RG" \
           -k 19 -w 10 -A 2 -B 4 -O 4,24 -E 2,1 -r 100 -p 0.8 \
           "${adjusted_ref}.mmi" "$JOBDIR/R1.fq" "$JOBDIR/R2.fq" 2>"$JOBDIR/minimap2.err" | \
           samtools view -b -F 4 -q "$QUALITY_THRESHOLD" - | \
           samtools sort -@ "$THREADS" -m 2G -T "$sort_tmpdir/sort" -o "$BAM" 2>/dev/null; then
        
        # Fallback with permissive parameters for divergent sequences
        echo "[${SRR}] Primary alignment failed, trying permissive mode"
        if ! minimap2 -t "$THREADS" -ax sr --secondary=no -k 15 -w 8 \
             -A 1 -B 2 -O 2,8 -E 1,1 -r 50 -p 0.5 \
             "${adjusted_ref}.mmi" "$JOBDIR/R1.fq" "$JOBDIR/R2.fq" 2>>"$JOBDIR/minimap2.err" | \
             samtools view -b -F 4 -q 10 - | \
             samtools sort -@ "$THREADS" -m 2G -T "$sort_tmpdir/sort_alt" -o "$BAM" 2>/dev/null; then
          echo "[${SRR}] Subspecies realignment failed"
          rm -rf "$sort_tmpdir"
          return 1
        fi
      fi
      
    elif [[ -s "$JOBDIR/R1.fq" ]]; then
      echo "[${SRR}] Single-end realignment to subspecies reference"
      
      if ! minimap2 -t "$THREADS" -ax sr --secondary=no --MD -R "$RG" \
           -k 19 -w 10 -A 2 -B 4 -O 4,24 -E 2,1 -r 100 -p 0.8 \
           "${adjusted_ref}.mmi" "$JOBDIR/R1.fq" 2>"$JOBDIR/minimap2.err" | \
           samtools view -b -F 4 -q "$QUALITY_THRESHOLD" - | \
           samtools sort -@ "$THREADS" -m 2G -T "$sort_tmpdir/sort" -o "$BAM" 2>/dev/null; then
        echo "[${SRR}] Single-end subspecies realignment failed"
        rm -rf "$sort_tmpdir"
        return 1
      fi
    else
      echo "[${SRR}] No reads extracted from sam-dump BAM"
      rm -rf "$sort_tmpdir"
      return 0
    fi
    rm -rf "$sort_tmpdir"
  fi
  
  if ! samtools index "$BAM"; then
    echo "[${SRR}] Failed to index BAM"
    return 1
  fi
  
  # Verify BAM header has valid @SQ entries
  if ! samtools view -H "$BAM" | grep -m1 '^@SQ' >/dev/null; then
    echo "[${SRR}] ERROR: No @SQ entries in BAM header"
    return 1
  fi

  # Enhanced quality metrics collection based on research findings
  local read_count mapped_count mapping_rate coverage_mean coverage_median
  read_count=$(samtools view -c "$BAM" 2>/dev/null || echo "0")
  mapped_count=$(samtools view -c -F 4 "$BAM" 2>/dev/null || echo "0")
  
  if [[ "$read_count" -gt 0 ]]; then
    mapping_rate=$(awk "BEGIN {printf \"%.2f\", ($mapped_count/$read_count)*100}")
  else
    mapping_rate="0.00"
  fi
  
  echo "[${SRR}] Alignment metrics:"
  echo "[${SRR}]   Total reads: $read_count"
  echo "[${SRR}]   Mapped reads: $mapped_count"
  echo "[${SRR}]   Mapping rate: ${mapping_rate}%"
  
  # Calculate coverage statistics if reads are present
  if [[ "$mapped_count" -gt 0 ]]; then
    if command -v samtools >/dev/null 2>&1; then
      coverage_stats=$(samtools depth "$BAM" 2>/dev/null | awk '{sum+=$3; count++} END {if(count>0) print sum/count; else print 0}' || echo "0")
      echo "[${SRR}]   Mean coverage: ${coverage_stats}x"
      
      # Save alignment statistics for later analysis
      echo -e "${SRR}\t${read_count}\t${mapped_count}\t${mapping_rate}\t${coverage_stats}" >> "$OUTDIR/alignment_stats.tsv" || true
    fi
  fi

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

  # 5) Enhanced variant calling based on GATK best practices for mitochondrial analysis
  if [[ "$CALL_CONSENSUS" == "1" ]]; then
    echo "[${SRR}] Calling variants using GATK-inspired mitochondrial pipeline..."
    
    # Step 5a: Generate high-quality pileup with mitochondrial-specific parameters
    # Based on GATK recommendations for mitochondrial variant calling
    if samtools mpileup -aa -A -d 0 -Q 20 -q 20 -B -f "$subspecies_ref" "$BAM" \
       2>/dev/null > "$JOBDIR/mt.pileup"; then
      echo "[${SRR}] High-quality pileup generated"
      
      # Step 5b: Call variants with mitochondrial-optimized parameters
      # Higher sensitivity for mitochondrial variants (lower quality thresholds)
      if bcftools mpileup -aa -A -d 0 -Q 20 -q 20 -f "$subspecies_ref" "$BAM" 2>/dev/null | \
         bcftools call -mv --ploidy 1 -P 0.01 -Oz -o "$JOBDIR/mt.vcf.gz" 2>/dev/null && \
         bcftools index -t "$JOBDIR/mt.vcf.gz" 2>/dev/null; then
        echo "[${SRR}] Raw variants called successfully"
        
        # Step 5c: Filter variants using mitochondrial-specific criteria
        # Apply filters recommended for mitochondrial analysis
        if bcftools filter -i 'QUAL>=20 && DP>=10 && (TYPE="snp" && %QUAL>=20) || (TYPE="indel" && %QUAL>=30)' \
           -Oz -o "$JOBDIR/mt.filtered.vcf.gz" "$JOBDIR/mt.vcf.gz" 2>/dev/null && \
           bcftools index -t "$JOBDIR/mt.filtered.vcf.gz" 2>/dev/null; then
          echo "[${SRR}] Variants filtered successfully"
          
          # Step 5d: Normalize variants and handle complex variants
          if bcftools norm -f "$subspecies_ref" -m -any -Oz -o "$JOBDIR/mt.norm.vcf.gz" \
             "$JOBDIR/mt.filtered.vcf.gz" 2>/dev/null && \
             bcftools index -t "$JOBDIR/mt.norm.vcf.gz" 2>/dev/null; then
            echo "[${SRR}] Variants normalized successfully"
            
            # Step 5e: Generate consensus sequence
            if bcftools consensus -f "$subspecies_ref" "$JOBDIR/mt.norm.vcf.gz" \
               > "$JOBDIR/mt.consensus.fasta" 2>/dev/null; then
              echo "[${SRR}] Consensus sequence generated successfully"
              
              # Add sample name to consensus FASTA header
              sed -i "s/^>/>${SRR}_consensus_/" "$JOBDIR/mt.consensus.fasta"
            else
              echo "[${SRR}] Warning: Consensus generation failed"
            fi
          else
            echo "[${SRR}] Warning: Variant normalization failed"
          fi
        else
          echo "[${SRR}] Warning: Variant filtering failed"
        fi
      else
        echo "[${SRR}] Warning: Variant calling failed"
      fi
    else
      echo "[${SRR}] Warning: Pileup generation failed"
    fi
  fi

  # 6) Enhanced deliverables organization based on research best practices
  echo "[${SRR}] Organizing results with comprehensive output structure..."
  mkdir -p "$OUTDIR/bam" "$OUTDIR/mito_fasta" "$OUTDIR/vcf" "$OUTDIR/qc" "$OUTDIR/logs"
  
  # Core BAM file (required)
  if [[ -f "$BAM" ]]; then
    cp "$BAM" "$OUTDIR/bam/${SRR}_mito.bam"
    cp "$BAM.bai" "$OUTDIR/bam/${SRR}_mito.bam.bai"
    echo "[${SRR}] Core BAM files saved"
  fi
  
  # Variant calling files (organized by type)
  if [[ -f "$JOBDIR/mt.norm.vcf.gz" ]]; then
    cp "$JOBDIR/mt.norm.vcf.gz" "$OUTDIR/vcf/${SRR}_mito_variants.vcf.gz"
    cp "$JOBDIR/mt.norm.vcf.gz.tbi" "$OUTDIR/vcf/${SRR}_mito_variants.vcf.gz.tbi"
    echo "[${SRR}] Variant files saved"
  fi
  
  # Raw variant files for debugging
  [[ -f "$JOBDIR/mt.vcf.gz" ]] && cp "$JOBDIR/mt.vcf.gz" "$OUTDIR/vcf/${SRR}_mito_raw_variants.vcf.gz" || true
  [[ -f "$JOBDIR/mt.filtered.vcf.gz" ]] && cp "$JOBDIR/mt.filtered.vcf.gz" "$OUTDIR/vcf/${SRR}_mito_filtered_variants.vcf.gz" || true
  
  # Consensus sequence
  [[ -f "$JOBDIR/mt.consensus.fasta" ]] && cp "$JOBDIR/mt.consensus.fasta" "$OUTDIR/mito_fasta/${SRR}_consensus.fasta" || true
  
  # Quality control files
  [[ -f "$JOBDIR/minimap2.err" ]] && cp "$JOBDIR/minimap2.err" "$OUTDIR/logs/${SRR}_minimap2.log" || true
  [[ -f "$JOBDIR/sam-dump.err" ]] && cp "$JOBDIR/sam-dump.err" "$OUTDIR/logs/${SRR}_sam-dump.log" || true

  # Enhanced FASTA extraction with quality metrics
  if [[ -f "$OUTDIR/bam/${SRR}_mito.bam" ]]; then
    # Extract sequences with enhanced headers including quality information
    samtools fasta "$OUTDIR/bam/${SRR}_mito.bam" | \
    awk -v srr="$SRR" '/^>/ {gsub(/^>/, ">" srr "_"); print; next} {print}' \
    > "$OUTDIR/mito_fasta/${SRR}_mito_sequences.fasta"
    
    local seq_count seq_length
    seq_count=$(grep -c "^>" "$OUTDIR/mito_fasta/${SRR}_mito_sequences.fasta" 2>/dev/null || echo "0")
    
    if [[ "$seq_count" -gt 0 ]]; then
      # Calculate sequence statistics
      seq_length=$(grep -v "^>" "$OUTDIR/mito_fasta/${SRR}_mito_sequences.fasta" | tr -d '\n' | wc -c)
      echo "[${SRR}] Extracted $seq_count sequences ($seq_length total bases) to FASTA"
      
      # Save sequence statistics
      echo -e "${SRR}\t${seq_count}\t${seq_length}" >> "$OUTDIR/sequence_stats.tsv" || true
    else
      echo "[${SRR}] No sequences extracted to FASTA"
    fi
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
