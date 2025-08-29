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
        if [[ "$sam_dump_available" != "true" ]]; then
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
        # Use -r option with reduced timeout and fewer lines for efficiency
        candidates=$(timeout 150 sam-dump -r "$header_source" 2>/dev/null | head -100 | grep '^@SQ' | awk '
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
            candidates=$(timeout 150 sam-dump -r "$header_source" 2>/dev/null | head -100 | grep '^@SQ' | awk '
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
        count=$(sam-dump --aligned-region "$contig" "$header_source" 2>/dev/null | \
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



# Function to extract MT reads using sam-dump (simplified from seqGet.sh)
extract_mito_with_sam_dump() {
    local srr="$1"
    local region="${2:-chrM}"  # Default to chrM if not specified
    local job_index="${3:-}"  # Optional job index for parallel processing
    
    # Check if sam-dump is available
    local sam_dump_available="${TOOL_sam_dump_AVAILABLE:-false}"
    if [[ "$sam_dump_available" != "true" ]]; then
        log_error "$srr" "sam-dump missing" "sam-dump command not found"
        return 1
    fi
    
    echo "  Attempting sam-dump extraction for region: $region (keeping original alignments)"
    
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
    # Use background process for progress monitoring
    if (fasterq-dump --stdout --no-cache -t "$fq_tmp" "$srr" 2>/dev/null | \
        minimap2 -ax sr -t "$THREADS" "$subspecies_ref" - 2>/dev/null | \
        samtools view -b -h -F 4 - | \
        samtools view -b -h - "$mt_region" > "$OUTDIR/bam/${srr}_mito.unsorted.bam") 2>/dev/null &
    then
        local pipeline_pid=$!
        
        # Monitor the pipeline if monitor_progress function is available
        if declare -f monitor_progress >/dev/null 2>&1; then
            if monitor_progress "$OUTDIR/bam/${srr}_mito.unsorted.bam" "$pipeline_pid" "fasterq-dump + minimap2 streaming" "$job_index"; then
                # Pipeline completed successfully
                wait "$pipeline_pid" 2>/dev/null || true
            else
                # Pipeline failed or was interrupted
                kill "$pipeline_pid" 2>/dev/null || true
                wait "$pipeline_pid" 2>/dev/null || true
                # Clean up process-specific temp directory
                rm -rf "$fq_tmp" 2>/dev/null || true
                log_error "$srr" "streaming alignment" "Pipeline interrupted or failed"
                return 1
            fi
        else
            # No progress monitoring available, just wait
            wait "$pipeline_pid"
        fi
        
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
# NOTE: This function assumes alignment data is available since main script pre-classifies SRRs
extract_mito_adaptive_streaming() {
    local srr="$1"
    local job_index="${2:-}"  # Optional job index for parallel processing
    local subspecies_ref=$(select_subspecies_reference "$srr")
    
    echo "  ${BLUE}${GEAR_SYMBOL}${NC} ADAPTIVE PIPELINE: Extracting existing alignments + subspecies realignment..."
    
    # Check if subspecies reference exists
    if [[ ! -f "$subspecies_ref" ]]; then
        echo "  Warning: Subspecies reference not found: $subspecies_ref"
        echo "  Falling back to default reference: $REF"
        subspecies_ref="$REF"
    fi
    
    # Check required tools first
    local minimap2_available="${TOOL_minimap2_AVAILABLE:-false}"
    if [[ "$minimap2_available" != "true" ]]; then
        log_error "$srr" "minimap2 missing" "minimap2 command not found for realignment"
        return 1
    fi
    
    # Note: Alignment status already determined in main pipeline, no need to re-check
    echo "  ${CYAN}${INFO_SYMBOL}${NC} Step 1: Auto-detecting mitochondrial contigs and extracting existing alignments"
    echo "  ${CYAN}${INFO_SYMBOL}${NC} Step 2: Realigning to subspecies-specific reference: $(basename "$subspecies_ref")"
    
    # Get target mitochondrial region name for the subspecies reference
    local mt_region=$(get_mt_region_name "$subspecies_ref")
    echo "  Target mitochondrial region in subspecies reference: $mt_region"
    
    # Auto-detect mitochondrial contig names from source data
    local detected_regions=""
    if detected_regions=$(detect_mito_contigs "$srr" true); then
        echo "  ${GREEN}${SUCCESS_SYMBOL}${NC} Auto-detected mitochondrial contig: $detected_regions"
        # Use the detected region as primary choice
        detected_regions="$detected_regions"
    else
        echo "  ${YELLOW}${WARNING_SYMBOL}${NC} Auto-detection failed, using standard region names"
        detected_regions="chrM MT chrMT"
    fi
    
    # Try each detected/fallback mitochondrial region
    for region in $detected_regions; do
        echo "  Attempting sam-dump --aligned-region $region extraction + realignment..."
        
        # Remove any existing incomplete output file
        rm -f "$OUTDIR/bam/${srr}_mito.unsorted.bam" 2>/dev/null
        
        # Pipeline: sam-dump --aligned-region -> fastq -> minimap2 realignment -> filter MT region
        # Use background process for progress monitoring if available
        if (sam-dump --aligned-region "$region" "$srr" 2>/dev/null | \
            samtools fastq - 2>/dev/null | \
            minimap2 -ax sr -t "$THREADS" "$subspecies_ref" - 2>/dev/null | \
            samtools view -b -h -F 4 - | \
            samtools view -b -h - "$mt_region" > "$OUTDIR/bam/${srr}_mito.unsorted.bam") 2>/dev/null &
        then
            local pipeline_pid=$!
            
            # Monitor the pipeline if monitor_progress function is available
            if declare -f monitor_progress >/dev/null 2>&1; then
                if monitor_progress "$OUTDIR/bam/${srr}_mito.unsorted.bam" "$pipeline_pid" "sam-dump + realignment ($region)" "$job_index"; then
                    # Pipeline completed successfully
                    wait "$pipeline_pid" 2>/dev/null || true
                else
                    # Pipeline failed or was interrupted
                    kill "$pipeline_pid" 2>/dev/null || true
                    wait "$pipeline_pid" 2>/dev/null || true
                    continue
                fi
            else
                # No progress monitoring available, just wait
                wait "$pipeline_pid"
            fi
            
            # Verify we got reads
            local read_count
            if [[ -f "$OUTDIR/bam/${srr}_mito.unsorted.bam" ]] && \
               read_count=$(samtools view -c "$OUTDIR/bam/${srr}_mito.unsorted.bam" 2>/dev/null) && \
               [[ "$read_count" -gt 0 ]]; then
                echo "  ${GREEN}${SUCCESS_SYMBOL}${NC} Successfully extracted $read_count reads via sam-dump --aligned-region $region + subspecies realignment"
                return 0
            else
                echo "  No reads found after sam-dump --aligned-region $region + realignment"
                rm -f "$OUTDIR/bam/${srr}_mito.unsorted.bam" 2>/dev/null
            fi
        else
            echo "  sam-dump --aligned-region $region + realignment pipeline failed to start"
        fi
    done
    
    echo "  ${YELLOW}${WARNING_SYMBOL}${NC} sam-dump --aligned-region extraction + realignment unsuccessful for all detected regions"
    
    # Fallback to streaming alignment
    echo "  ${BLUE}${GEAR_SYMBOL}${NC} Falling back to direct streaming FASTQ + minimap2 alignment..."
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
    
    # Try chrM region first, then MT region if chrM fails (based on seqGet.sh approach)
    if extract_mito_with_sam_dump "$SRR" "chrM" "$INDEX"; then
        READ_COUNT=$(samtools view -c "$OUTDIR/bam/${SRR}_mito.unsorted.bam" 2>/dev/null || echo "0")
        log_success "$SRR" "sam-dump chrM extraction" "$INDEX"
    elif extract_mito_with_sam_dump "$SRR" "MT" "$INDEX"; then
        READ_COUNT=$(samtools view -c "$OUTDIR/bam/${SRR}_mito.unsorted.bam" 2>/dev/null || echo "0")
        log_success "$SRR" "sam-dump MT extraction" "$INDEX"
    else
        echo "  sam-dump failed for both chrM and MT regions"
        log_error "$SRR" "sam-dump" "Failed to extract reads with sam-dump, falling back to streaming approach" "$INDEX"
        
        # Fallback to streaming fasterq-dump approach
        if extract_mito_with_fastq "$SRR" "$INDEX"; then
            READ_COUNT=$(samtools view -c "$OUTDIR/bam/${SRR}_mito.unsorted.bam" 2>/dev/null || echo "0")
            log_success "$SRR" "streaming alignment fallback" "$INDEX"
        else
            log_error "$SRR" "streaming fallback" "Both sam-dump and streaming approaches failed" "$INDEX"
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
