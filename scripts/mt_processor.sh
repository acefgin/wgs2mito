#!/usr/bin/env bash
set -euo pipefail

# mt_processor.sh (with data-access alignment check)
# Usage:
#   bash mt_processor.sh SRR123456 "/path/to/mt_ref.fasta" /path/to/outdir [threads]
#
# Outputs:
#   outdir/bam/${SRR}.mt.sorted.bam(.bai)
#   outdir/vcf/${SRR}.variants.{bcf(.csi),vcf.gz(.tbi)}
#   outdir/consensus/${SRR}.consensus.fa
#   outdir/${SRR}.depth.tsv
#
# Deps: sra-tools (prefetch, fasterq-dump, sam-dump), samtools, minimap2, bcftools, curl (optional)

SRR="${1:?SRR accession required}"
REF="${2:?Path to mitochondrial reference FASTA required}"
OUTDIR="${3:?Output directory required}"
THREADS="${4:-8}"

# Normalize OUTDIR path - remove all trailing slashes to prevent double slashes
OUTDIR="${OUTDIR%"${OUTDIR##*[!/]}"}"

# Ensure base output directory exists before proceeding
if ! mkdir -p "$OUTDIR"/{bam,vcf,consensus,logs,tmp}; then
  echo "FATAL: Could not create output directory structure: $OUTDIR" >&2
  echo "This may indicate:" >&2
  echo "  - Insufficient permissions" >&2
  echo "  - Parent directory doesn't exist (e.g., /mnt/data/ on AWS)" >&2
  echo "  - Disk space issues" >&2
  echo "Current user: $(whoami)" >&2
  echo "Directory path: $OUTDIR" >&2
  exit 1
fi
# Use separate tmp structure - prefer local NVMe if available
: "${TMPDIR:=$OUTDIR/tmp}"
mkdir -p "$TMPDIR"
LOG="$OUTDIR/logs/${SRR}.log"

# Storage optimization: Clean up any leftover temp files from previous runs
cleanup_temp_files() {
  local temp_pattern="$1"
  local description="$2"
  if [[ -n "$(find "$TMPDIR" -name "$temp_pattern" -type f 2>/dev/null)" ]]; then
    local size=$(du -sh "$TMPDIR"/*"$temp_pattern"* 2>/dev/null | awk '{sum+=$1} END{print sum}' || echo "0")
    log "Cleaning up leftover $description files ($size)"
    find "$TMPDIR" -name "$temp_pattern" -type f -delete 2>/dev/null || true
  fi
}

# Clean up any leftover files from previous runs
cleanup_temp_files "fasterq.tmp*" "fasterq temporary"
cleanup_temp_files "*${SRR}*" "previous run temporary"

# ---------- timing setup ---------------------------------------------------
START_TIME=$(date +%s)
START_TIME_READABLE=$(date +'%F %T')

# ---------- enhanced logging utils ----------------------------------------------------
# Function to filter out verbose percentage-only progress output from fasterq-dump
filter_fasterq_spam() {
    # Remove lines that are predominantly percentage values
    grep -v -E "^[[:space:]]*[0-9]+\.[0-9]+%([[:space:]]+[0-9]+\.[0-9]+%)*[[:space:]]*$" | \
    grep -v -E "^[[:space:]]*-[[:space:]]*[0-9]+\.[0-9]+%([[:space:]]+[0-9]+\.[0-9]+%)*[[:space:]]*$" | \
    grep -v -E "^[[:space:]]*[0-9]+\.[0-9]+%-([[:space:]]*[0-9]+\.[0-9]+%)*[[:space:]]*$" | \
    # Keep lines that have actual content beyond just percentages
    grep -E "." || true
}
log() { echo "[$(date +'%F %T')] [$SRR] $*" >&2; }
log_error() { echo "[$(date +'%F %T')] [$SRR] ERROR: $*" >&2; }
log_warn() { echo "[$(date +'%F %T')] [$SRR] WARN: $*" >&2; }
log_debug() { 
    if [[ "${DEBUG:-0}" == "1" ]]; then
        echo "[$(date +'%F %T')] [$SRR] DEBUG: $*" >&2; 
    fi
}
log_timing() {
    local current_time=$(date +%s)
    local elapsed=$((current_time - START_TIME))
    local hours=$((elapsed / 3600))
    local minutes=$(((elapsed % 3600) / 60))
    local seconds=$((elapsed % 60))
    printf "[$(date +'%F %T')] [$SRR] TIMING: %02d:%02d:%02d elapsed | %s\n" "$hours" "$minutes" "$seconds" "$*" >&2
}

# Enhanced error handling
handle_critical_error() {
    local error_msg="$1"
    local exit_code="${2:-1}"
    
    log_error "CRITICAL ERROR: $error_msg"
    log_error "Process will exit with code $exit_code"
    
    # Capture system state for debugging
    log_error "System state at error:"
    log_error "  Available disk space: $(df -h "$TMPDIR" 2>/dev/null | tail -1 || echo 'unknown')"
    log_error "  Memory usage: $(free -h | grep Mem: || echo 'unknown')"
    log_error "  Active processes: $(pgrep -f "$SRR" 2>/dev/null | wc -l || echo '0')"
    
    # Clean up before exit
    log_error "Performing emergency cleanup..."
    rm -rf "$TMPDIR"/*"$SRR"* 2>/dev/null || true
    
    exit "$exit_code"
}
require() { for b in "$@"; do command -v "$b" >/dev/null || { echo "ERROR: '$b' not found" >&2; exit 127; }; done; }

# ---------- enhanced alignment availability check via NCBI backend API -----
check_data_access_page() {
    local srr="$1"
    echo "  Checking NCBI backend API for alignment data for $srr..." >&2
    
    # Check if curl is available
    if ! command -v curl >/dev/null 2>&1; then
        echo "    curl not available, cannot check data access API" >&2
        return 2  # Return 2 to indicate method unavailable
    fi
    
    # Use the backend API that provides XML data instead of the HTML frontend
    local api_url="https://trace.ncbi.nlm.nih.gov/Traces/sra-db-be/run?acc=${srr}&display=data-access"
    local temp_xml="${TMPDIR}/data_access_${srr}.xml"
    
    # Download the API response with timeout
    echo "    Fetching API data..." >&2
    if ! timeout 30 curl -s -L -o "$temp_xml" "$api_url" 2>/dev/null; then
        echo "    Failed to fetch API data for $srr" >&2
        rm -f "$temp_xml"
        return 1
    fi
    
    # Check if XML was downloaded successfully
    if [[ ! -s "$temp_xml" ]]; then
        echo "    Empty or invalid API response for $srr" >&2
        rm -f "$temp_xml"
        return 1
    fi
    
    # Check if it's valid XML (starts with <?xml)
    if ! head -1 "$temp_xml" | grep -q "<?xml"; then
        echo "    Invalid XML response for $srr" >&2
        rm -f "$temp_xml"
        return 1
    fi
    
    local has_alignment_info=false
    local has_original_bam=false
    local alignment_urls=()
    local found_file_types=()
    
    # Check for AlignInfo section (indicates aligned data exists)
    if grep -q "<AlignInfo" "$temp_xml"; then
        has_alignment_info=true
        echo "    ✓ Found AlignInfo section (alignment data exists)" >&2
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
                    echo "    ✓ Found original ${file_type,,} file: $file_url" >&2
                fi
            fi
        done <<< "$original_files"
        
        if [[ ${#found_file_types[@]} -gt 0 ]]; then
            echo "    ✓ Found original alignment files: ${found_file_types[*]}" >&2
        fi
    fi
    
    # Also check for any BAM/CRAM files (even if not marked as "Original")
    if [[ "$has_original_bam" == "false" ]]; then
        local any_bam_files
        any_bam_files=$(grep -E 'semantic_name="(bam|cram|sam)"' "$temp_xml" 2>/dev/null || true)
        
        if [[ -n "$any_bam_files" ]]; then
            echo "    ✓ Found alignment files (not marked as Original)" >&2
            has_original_bam=true
            
            # Extract URLs for any alignment files
            while IFS= read -r line; do
                if [[ -n "$line" ]] && [[ "$line" =~ url=\"([^\"]+)\" ]]; then
                    alignment_urls+=("${BASH_REMATCH[1]}")
                fi
            done <<< "$any_bam_files"
        fi
    fi
    
    # Clean up temporary file
    rm -f "$temp_xml"
    
    # Export alignment URLs for potential use
    if [[ ${#alignment_urls[@]} -gt 0 ]]; then
        export "ALIGNMENT_URLS_${srr//-/_}"="${alignment_urls[*]}"
        export "S3_URLS_${srr//-/_}"="${alignment_urls[*]}"  # Keep old variable for compatibility
    fi
    
    # Determine if alignment data is available
    if [[ "$has_alignment_info" == "true" ]] && [[ "$has_original_bam" == "true" ]]; then
        echo "    ✓ Alignment data confirmed available for $srr" >&2
        return 0
    elif [[ "$has_alignment_info" == "true" ]] || [[ "$has_original_bam" == "true" ]]; then
        echo "    ✓ Alignment data likely available for $srr" >&2
        return 0
    else
        echo "    ✗ No alignment data found for $srr" >&2
        return 1
    fi
}

# ---------- other helpers --------------------------------------------------
detect_mito_region() {
  local testnames=("chrM" "MT" "M" "chrMT" "NC_010339.1" "NC_005089.1" "J01415.2" "mitochondrion_genome" "mitochondrion")
  for name in "${testnames[@]}"; do
    log_debug "Testing mito region name: $name"
    # Test if sam-dump can extract data for this region name
    if timeout 15s bash -c "sam-dump --aligned-region \"${name}:1-100\" \"${SRR}\" 2>/dev/null | head -c1 >/dev/null"; then
      log_debug "sam-dump responds to region name: $name"
      
      # Additional validation: try to extract a small sample and check if it looks reasonable
      local test_output
      test_output=$(timeout 10s bash -c "sam-dump --aligned-region \"${name}:1-1000\" \"${SRR}\" 2>/dev/null | head -5")
      
      if [[ -n "$test_output" ]]; then
        # Check if the output contains SAM format data (starts with @ for headers or has tab-separated fields)
        if echo "$test_output" | grep -q -E "^@|^[^@].*\t"; then
          log_debug "Region $name produces valid SAM output"
          echo "$name"
          return 0
        else
          log_debug "Region $name produces invalid SAM output"
        fi
      else
        log_debug "Region $name produces no output"
      fi
    else
      log_debug "sam-dump does not respond to region name: $name"
    fi
  done
  
  log_debug "No valid mitochondrial region name found"
  return 1
}

index_ref() {
  if [[ ! -f "${REF}.fai" ]]; then
    log "Indexing reference (faidx)"
    samtools faidx "$REF"
  fi
  local header
  header=$(grep "^>" "$REF" | head -n1 | sed 's/^>//')
  if [[ "$header" != "chrM" ]]; then
    local ALIAS="$OUTDIR/tmp/ref_chrM.fasta"
    local LOCK_FILE="$ALIAS.lock"
    
    # Use file locking to prevent race conditions in parallel processing
    if [[ ! -f "$ALIAS" ]]; then
      log "Creating chrM-aliased reference"
      
      # Ensure the tmp directory exists with robust error handling
      local alias_dir
      alias_dir="$(dirname "$ALIAS")"
      if ! mkdir -p "$alias_dir"; then
        log_error "Failed to create directory: $alias_dir"
        exit 1
      fi
      
      # Use flock if available, otherwise use a simple lock file approach
      if command -v flock >/dev/null 2>&1; then
        # Use flock for atomic file creation
        (
          flock -x 200
          # Double-check inside the lock to avoid duplicate work
          if [[ ! -f "$ALIAS" ]]; then
            log "Creating chrM-aliased reference (with flock protection)"
            # Create temporary file first, then move atomically
            local TEMP_ALIAS="${ALIAS}.tmp.$$"
            if ! sed '1s/^>.*/>chrM/' "$REF" > "$TEMP_ALIAS"; then
              rm -f "$TEMP_ALIAS"
              log_error "Failed to create chrM-aliased reference: $ALIAS"
              exit 1
            fi
            if ! mv "$TEMP_ALIAS" "$ALIAS"; then
              rm -f "$TEMP_ALIAS"
              log_error "Failed to move chrM-aliased reference to final location: $ALIAS"
              exit 1
            fi
            if ! samtools faidx "$ALIAS"; then
              log_error "Failed to index chrM-aliased reference: $ALIAS"
              exit 1
            fi
            log "Successfully created and indexed chrM-aliased reference"
          else
            log "chrM-aliased reference already exists (created by another process)"
          fi
        ) 200>"$LOCK_FILE"
        # Clean up lock file
        rm -f "$LOCK_FILE"
      else
        # Fallback: simple lock file approach (less robust but better than nothing)
        local timeout=60
        local waited=0
        while [[ -f "$LOCK_FILE" ]] && [[ $waited -lt $timeout ]]; do
          log "Waiting for chrM reference creation lock (${waited}s/${timeout}s)..."
          sleep 1
          waited=$((waited + 1))
        done
        
        if [[ $waited -ge $timeout ]]; then
          log_warn "Lock timeout reached, proceeding anyway (may cause race condition)"
          rm -f "$LOCK_FILE"
        fi
        
        # Create lock file and proceed
        echo "$$" > "$LOCK_FILE"
        
        # Double-check inside the lock
        if [[ ! -f "$ALIAS" ]]; then
          log "Creating chrM-aliased reference (with simple lock protection)"
          # Create temporary file first, then move atomically
          local TEMP_ALIAS="${ALIAS}.tmp.$$"
          if ! sed '1s/^>.*/>chrM/' "$REF" > "$TEMP_ALIAS"; then
            rm -f "$TEMP_ALIAS" "$LOCK_FILE"
            log_error "Failed to create chrM-aliased reference: $ALIAS"
            exit 1
          fi
          if ! mv "$TEMP_ALIAS" "$ALIAS"; then
            rm -f "$TEMP_ALIAS" "$LOCK_FILE"
            log_error "Failed to move chrM-aliased reference to final location: $ALIAS"
            exit 1
          fi
          if ! samtools faidx "$ALIAS"; then
            rm -f "$LOCK_FILE"
            log_error "Failed to index chrM-aliased reference: $ALIAS"
            exit 1
          fi
          log "Successfully created and indexed chrM-aliased reference"
        else
          log "chrM-aliased reference already exists (created by another process)"
        fi
        
        # Clean up lock file
        rm -f "$LOCK_FILE"
      fi
    else
      log "chrM-aliased reference already exists"
    fi
  fi
}

require prefetch fasterq-dump sam-dump samtools minimap2 bcftools

# ---------- pipeline start -------------------------------------------------
log "=========================================="
log "PIPELINE START for $SRR"
log "Start time: $START_TIME_READABLE"
log "Reference: $REF"
log "Output directory: $OUTDIR"
log "Threads: $THREADS"
log "=========================================="

index_ref
ALIAS_REF="$OUTDIR/tmp/ref_chrM.fasta"; [[ -f "$ALIAS_REF" ]] || ALIAS_REF="$REF"

BAM_SORT="$OUTDIR/bam/${SRR}.mt.sorted.bam"

# ---------- STEP 0: use the data-access page to decide the branch ----------
log "Probing alignment availability via NCBI data-access page…"
log_timing "Starting alignment availability check"
ALIGN_AVAIL=1
if check_data_access_page "$SRR"; then
  ALIGN_AVAIL=0
fi
log_timing "Completed alignment availability check"

# ---------- STEP 1: try sam-dump aligned-region if alignment seems present --
if [[ $ALIGN_AVAIL -eq 0 ]]; then
  log "Attempting direct mito extraction via sam-dump (aligned runs)…"
  log_timing "Starting sam-dump extraction"
  set +e
  REGION_NAME="$(detect_mito_region)"
  DETECT_RC=$?
  set -e
  if [[ $DETECT_RC -eq 0 ]]; then
    log "Detected mito region in SRA header: ${REGION_NAME}"
    sam-dump --primary --header --aligned-region "$REGION_NAME" "$SRR" \
      | samtools view -b - \
      | samtools sort -@ "$THREADS" -o "$BAM_SORT"
    samtools index "$BAM_SORT"
    
    # Validate that we actually extracted mitochondrial reads
    log "Validating extracted reads contain mitochondrial data"
    MITO_READS=$(samtools idxstats "$BAM_SORT" | grep -E "^(chrM|MT|M|chrMT|NC_[0-9]+\.[0-9]+|mitochondr)" | awk '{sum+=$3} END{print sum+0}')
    TOTAL_READS=$(samtools idxstats "$BAM_SORT" | awk '{sum+=$3} END{print sum+0}')
    
    log "Extracted reads: $TOTAL_READS total, $MITO_READS mitochondrial"
    
    if [[ $MITO_READS -gt 0 ]]; then
      EXTRACT_MODE="sam-dump"
      log_timing "Completed sam-dump extraction successfully"
    else
      log_warn "sam-dump extracted $TOTAL_READS reads but none are mitochondrial"
      log_warn "Available chromosomes: $(samtools idxstats "$BAM_SORT" | head -5 | cut -f1 | tr '\n' ' ')"
      log "No mitochondrial chromosome found in aligned data - will fallback to FASTQ processing"
      
      # Clean up the failed BAM file
      rm -f "$BAM_SORT" "$BAM_SORT.bai"
      
      EXTRACT_MODE="unknown-aligned"
      log_timing "sam-dump extraction failed - no mitochondrial reads found"
    fi
  else
    log "Could not detect mito contig name via sam-dump probe."
    EXTRACT_MODE="unknown-aligned"
    log_timing "sam-dump extraction failed - no mito region detected"
  fi
else
  EXTRACT_MODE="unaligned"
  log_timing "Skipping sam-dump - no alignment data detected"
fi

# ---------- (optional) STEP 1b: try streaming BAM/CRAM from S3/HTTPS -------
# If data-access page exposed URLs and sam-dump didn't succeed, try to stream.
if [[ "${EXTRACT_MODE}" == "unknown-aligned" ]]; then
  VAR_NAME="S3_URLS_${SRR//-/_}"; S3_LIST="${!VAR_NAME:-}"
  if [[ -n "$S3_LIST" ]]; then
    log "Trying to stream alignment from data-access URLs…"
    log_timing "Starting S3/HTTPS streaming attempt"
    # pick the first BAM/CRAM and (if present) its index
    IFS=' ' read -r -a URLS <<< "$S3_LIST"
    BAM_URL=""; BAI_URL=""
    for u in "${URLS[@]}"; do
      [[ -z "$BAM_URL" && "$u" =~ \.bam($|\?) ]] && BAM_URL="$u"
      [[ -z "$BAI_URL" && "$u" =~ \.bai($|\?) ]] && BAI_URL="$u"
      [[ -z "$BAM_URL" && "$u" =~ \.cram($|\?) ]] && BAM_URL="$u"
      [[ -z "$BAI_URL" && ( "$u" =~ \.crai($|\?) || "$u" =~ \.crai\.txt($|\?) ) ]] && BAI_URL="$u"
    done
    if [[ -n "$BAM_URL" ]]; then
      # htslib can often auto-locate the index if it's next to the BAM; if not, try $HTS_IDX
      export HTS_IDX_FILE_MAX=200000000
      [[ -n "$BAI_URL" ]] && export HTS_PATH="$BAI_URL"
      log "Streaming: $BAM_URL"
      # We still need a region name; try common aliases against the streamed header
      set +e
      REGION=""
      for n in "chrM" "MT" "M" "chrMT" "NC_010339.1" "NC_005089.1" "J01415.2"; do
        if timeout 20s samtools view -H "$BAM_URL" 2>/dev/null | grep -q "SN:${n}\b"; then REGION="$n"; break; fi
      done
      set -e
      if [[ -n "$REGION" ]]; then
        log "Found mito contig in streamed header: $REGION"
        samtools view -b "$BAM_URL" "$REGION" \
          | samtools sort -@ "$THREADS" -o "$BAM_SORT"
        samtools index "$BAM_SORT"
        EXTRACT_MODE="bam-stream"
        log_timing "Completed S3/HTTPS streaming successfully"
      else
        log "Could not identify mito contig in streamed header; will fall back to FASTQ."
        log_timing "S3/HTTPS streaming failed - no mito contig found"
      fi
    else
      log "No BAM/CRAM URL found on data-access page."
      log_timing "S3/HTTPS streaming failed - no URLs found"
    fi
  fi
fi

# ---------- STEP 2: fallback to FASTQ + minimap2 if needed ------------------
if [[ ! -f "$BAM_SORT" ]]; then
  log "Falling back to FASTQ + minimap2 alignment."
  log_timing "Starting FASTQ fallback process"
  
  # Use local NVMe for SRA cache and FASTQ processing to minimize EBS usage
  SRA_CACHE_DIR="${TMPDIR}/sra_cache"
  FASTQ_DIR="${TMPDIR}/fastq"
  mkdir -p "$SRA_CACHE_DIR" "$FASTQ_DIR"
  
  PREFETCH_VERIFY_OPTS=${PREFETCH_VERIFY_OPTS:-"--verify no"}   # set to "" to use defaults
  PREFETCH_MAX_SIZE=${PREFETCH_MAX_SIZE:-"100G"}  # Increased to 100G to handle very large files (61GB+)
  
  log_timing "Starting prefetch download"
  # Use prefetch quiet mode to suppress verbose output
  prefetch --quiet -O "$SRA_CACHE_DIR" --max-size "$PREFETCH_MAX_SIZE" $PREFETCH_VERIFY_OPTS "$SRR" || true
  log_timing "Completed prefetch download"

  log "Converting to FASTQ (fasterq-dump)"
  log_timing "Starting FASTQ conversion"
  
  # Check available space and set disk limits for fasterq-dump
  AVAILABLE_SPACE_GB=$(df -BG "$TMPDIR" | tail -1 | awk '{print int($4)}')
  log "Available space for FASTQ conversion: ${AVAILABLE_SPACE_GB}GB"
  
  # Set disk limit to 90% of available space (or use environment variable if set)
  FASTERQ_DISK_LIMIT=${FASTERQ_DISK_LIMIT:-$((AVAILABLE_SPACE_GB * 90 / 100))}
  
  # Cap at 200GB - fasterq-dump has a maximum limit around 200-250GB
  if [[ $FASTERQ_DISK_LIMIT -gt 200 ]]; then
    FASTERQ_DISK_LIMIT=200
    log "Capping disk limit to 200GB (fasterq-dump maximum)"
  fi
  
  # Minimum 50GB required, warn if less
  if [[ $FASTERQ_DISK_LIMIT -lt 50 ]]; then
    log "WARNING: Limited disk space for FASTQ conversion (${FASTERQ_DISK_LIMIT}GB). 50GB+ recommended."
  fi
  
  # Set temporary disk limit for fasterq-dump (in GB)
  export VDB_MBYTES_TO_CACHE=$((FASTERQ_DISK_LIMIT * 1024))
  
  # Use fasterq-dump with proper NVMe disk management to avoid space issues
  log "Using fasterq-dump with NVMe storage optimization"
  
  # Clean up any stale temp files from failed runs
  rm -rf "$TMPDIR"/fasterq.tmp.* 2>/dev/null || true
  
  # Clear any existing VDB configuration that might interfere
  unset VDB_CONFIG
  export NCBI_VDB_QUALITY=R  # Use raw quality scores to save space
  
  # Check available space before starting
  NVME_FREE_GB=$(df -BG "$TMPDIR" | tail -1 | awk '{print int($4)}')
  log "Available NVMe space: ${NVME_FREE_GB}GB (need ~400GB for 60GB+ samples)"
  
  # Warn if space might be tight
  if [[ $NVME_FREE_GB -lt 400 ]]; then
    log "WARNING: Limited NVMe space (${NVME_FREE_GB}GB). May need to reduce threads or use single-step approach."
  fi
  
  # Use fasterq-dump directly (one-step, no .sra left behind)
  log "Extracting FASTQ using fasterq-dump (one-step approach)..."
  
  # Adjust threads based on available space
  FASTQ_THREADS="$THREADS"
  if [[ $NVME_FREE_GB -lt 300 ]]; then
    FASTQ_THREADS=1
    log "Reducing threads to 1 due to limited space (${NVME_FREE_GB}GB available)"
  elif [[ $NVME_FREE_GB -lt 500 ]]; then
    FASTQ_THREADS=$((THREADS > 2 ? 2 : THREADS))
    log "Reducing threads to $FASTQ_THREADS due to moderate space (${NVME_FREE_GB}GB available)"
  fi
  
  # Enhanced fasterq-dump with progress monitoring and error handling
  log "Starting fasterq-dump with enhanced monitoring..."
  log_debug "Command: fasterq-dump --threads $FASTQ_THREADS --temp $TMPDIR --outdir $FASTQ_DIR --split-files $SRR"
  
  # Create a named pipe for monitoring fasterq-dump output
  fasterq_output="$TMPDIR/fasterq_${SRR}.output"
  mkfifo "$fasterq_output" 2>/dev/null || handle_critical_error "Failed to create monitoring pipe"
  
  # Start fasterq-dump in background with output capture
  fasterq-dump --threads "$FASTQ_THREADS" --temp "$TMPDIR" --outdir "$FASTQ_DIR" --split-files "$SRR" > "$fasterq_output" 2>&1 &
  fasterq_pid=$!
  
  log "fasterq-dump started (PID: $fasterq_pid)"
  
  # Monitor the process and output with CPU-based activity detection
  fasterq_success=false
  last_cpu_check=$(date +%s)
  last_cpu_time=0
  prev_size=""  # Initialize for temp directory size monitoring
  cpu_inactive_threshold=3600  # 1 hour of no CPU activity
  check_interval=60  # Check every minute
  
  {
    while kill -0 "$fasterq_pid" 2>/dev/null; do
      # Check for recent output (non-blocking)
      if read -t "$check_interval" line < "$fasterq_output"; then
        # Filter out verbose progress percentages but keep important messages
        if echo "$line" | filter_fasterq_spam | grep -q .; then
          echo "$line" >&2
          
          # Look for progress indicators (but not percentage spam)
          if echo "$line" | grep -q "spots read\|written\|progress\|MB\|GB\|reads processed"; then
            log_debug "Progress: $line"
          fi
        fi
      fi
      
      # CPU-based activity monitoring
      current_time=$(date +%s)
      if [[ $((current_time - last_cpu_check)) -ge $check_interval ]]; then
        # Get CPU time for the process (user + system time in seconds)
        if ps -p "$fasterq_pid" -o pid,cputime,pcpu,rss >/dev/null 2>&1; then
          cpu_info=$(ps -p "$fasterq_pid" -o pid,cputime,pcpu,rss --no-headers 2>/dev/null)
          if [[ -n "$cpu_info" ]]; then
            # Extract CPU time (format: MM:SS or HH:MM:SS)
            cpu_time_str=$(echo "$cpu_info" | awk '{print $2}')
            pcpu=$(echo "$cpu_info" | awk '{print $3}' | cut -d. -f1)  # CPU percentage
            rss_kb=$(echo "$cpu_info" | awk '{print $4}')  # Memory in KB
            
            # Convert CPU time to seconds for comparison
            if [[ "$cpu_time_str" =~ ^([0-9]+):([0-9]+):([0-9]+)$ ]]; then
              # HH:MM:SS format
              hours=${BASH_REMATCH[1]#0}; [[ -z "$hours" ]] && hours=0
              minutes=${BASH_REMATCH[2]#0}; [[ -z "$minutes" ]] && minutes=0
              seconds=${BASH_REMATCH[3]#0}; [[ -z "$seconds" ]] && seconds=0
              current_cpu_time=$((hours * 3600 + minutes * 60 + seconds))
            elif [[ "$cpu_time_str" =~ ^([0-9]+):([0-9]+)$ ]]; then
              # MM:SS format
              minutes=${BASH_REMATCH[1]#0}; [[ -z "$minutes" ]] && minutes=0
              seconds=${BASH_REMATCH[2]#0}; [[ -z "$seconds" ]] && seconds=0
              current_cpu_time=$((minutes * 60 + seconds))
            else
              current_cpu_time=0
            fi
            
            # Check if CPU time has increased (process is active)
            if [[ $current_cpu_time -gt $last_cpu_time ]] || [[ $pcpu -gt 0 ]]; then
              log_debug "Process active - CPU time: $cpu_time_str, CPU%: $pcpu%, Memory: ${rss_kb}KB"
              last_cpu_time=$current_cpu_time
              last_cpu_check=$current_time
            else
              # Check how long since last CPU activity
              inactive_time=$((current_time - last_cpu_check))
              log_debug "No CPU activity detected - idle for ${inactive_time}s (CPU: $cpu_time_str, Mem: ${rss_kb}KB)"
              
              # Also check temp directory growth as secondary indicator
              if [[ -d "$TMPDIR" ]]; then
                current_size=$(du -s "$TMPDIR" 2>/dev/null | cut -f1 || echo "0")
                if [[ -n "$prev_size" && $current_size -gt $prev_size ]]; then
                  log_debug "Temp directory growing: ${current_size}KB (was ${prev_size}KB) - process likely active"
                  last_cpu_check=$current_time  # Reset inactivity timer
                else
                  log_debug "Temp directory size: ${current_size}KB (no growth detected)"
                fi
                prev_size=$current_size
              fi
              
              # Only terminate if truly hung (no CPU activity AND no disk growth)
              if [[ $inactive_time -gt $cpu_inactive_threshold ]]; then
                log_error "fasterq-dump appears truly hung:"
                log_error "  - No CPU activity for ${inactive_time}s (threshold: ${cpu_inactive_threshold}s)"
                log_error "  - CPU time stuck at: $cpu_time_str"
                log_error "  - Memory usage: ${rss_kb}KB"
                log_error "Terminating hung process..."
                kill -TERM "$fasterq_pid" 2>/dev/null || true
                sleep 10
                kill -KILL "$fasterq_pid" 2>/dev/null || true
                break
              fi
            fi
          else
            log_warn "Could not get CPU info for PID $fasterq_pid"
          fi
        else
          log_warn "Process $fasterq_pid no longer exists"
          break
        fi
      fi
    done
  } &
  monitor_pid=$!
  
  # Wait for fasterq-dump to complete
  if wait "$fasterq_pid"; then
    fasterq_success=true
    log "Successfully extracted FASTQ using fasterq-dump"
    log "Skipping compression to reduce CPU load and processing time"
  else
    fasterq_exit_code=$?
    log_error "fasterq-dump failed with exit code: $fasterq_exit_code"
  fi
  
  # Clean up monitoring
  kill "$monitor_pid" 2>/dev/null || true
  wait "$monitor_pid" 2>/dev/null || true
  rm -f "$fasterq_output" 2>/dev/null || true
  
  if [[ "$fasterq_success" == "true" ]]; then
    log "FASTQ extraction completed successfully"
  else
    log_warn "fasterq-dump failed, trying two-step approach with prefetch..."
    
    # Enhanced two-step approach with better error handling
    log "Attempting prefetch with enhanced monitoring..."
    if timeout 3600 prefetch --quiet --verify no --max-size "$PREFETCH_MAX_SIZE" --output-directory "$SRA_CACHE_DIR" "$SRR"; then
      log "Prefetch successful, now running fasterq-dump with monitoring..."
      
      # Use the same enhanced monitoring for the retry
      fasterq_retry_output="$TMPDIR/fasterq_retry_${SRR}.output"
      mkfifo "$fasterq_retry_output" 2>/dev/null || handle_critical_error "Failed to create retry monitoring pipe"
      
      timeout 7200 fasterq-dump --threads "$FASTQ_THREADS" --temp "$TMPDIR" --outdir "$FASTQ_DIR" --split-files "$SRR" > "$fasterq_retry_output" 2>&1 &
      retry_pid=$!
      
      # Monitor retry attempt
      retry_success=false
      while kill -0 "$retry_pid" 2>/dev/null; do
        if read -t 60 line < "$fasterq_retry_output"; then
          # Filter out verbose progress percentages but keep important messages
          if echo "$line" | filter_fasterq_spam | grep -q .; then
            echo "$line" >&2
          fi
        fi
      done &
      retry_monitor_pid=$!
      
      if wait "$retry_pid"; then
        retry_success=true
        log "Successfully extracted FASTQ using two-step approach"
        
        # Clean up SRA file immediately after successful extraction
        rm -f "$SRA_CACHE_DIR"/"${SRR}"* 2>/dev/null || true
        log "Skipping compression to reduce CPU load and processing time"
      fi
      
      # Clean up retry monitoring
      kill "$retry_monitor_pid" 2>/dev/null || true
      wait "$retry_monitor_pid" 2>/dev/null || true
      rm -f "$fasterq_retry_output" 2>/dev/null || true
      
      if [[ "$retry_success" != "true" ]]; then
        handle_critical_error "fasterq-dump failed even with two-step approach for $SRR" 1
      fi
    else
      handle_critical_error "Both prefetch and fasterq-dump failed for $SRR" 1
    fi
  fi
    
  log_timing "Completed FASTQ conversion"
  
  # Clean up SRA cache immediately after FASTQ extraction
  log "Cleaning up SRA cache ($(du -sh "$SRA_CACHE_DIR" 2>/dev/null | cut -f1 || echo "unknown"))"
  rm -rf "$SRA_CACHE_DIR"

  # Detect FASTQ files (prioritize uncompressed files)
  R1=""; R2=""; PAIRED=0
  
  if [[ -f "$FASTQ_DIR/${SRR}_1.fastq" ]]; then
    R1="$FASTQ_DIR/${SRR}_1.fastq"
    R2="$FASTQ_DIR/${SRR}_2.fastq"
    PAIRED=1
  elif [[ -f "$FASTQ_DIR/${SRR}_1.fastq.gz" ]]; then
    R1="$FASTQ_DIR/${SRR}_1.fastq.gz"
    R2="$FASTQ_DIR/${SRR}_2.fastq.gz"
    PAIRED=1
  elif [[ -f "$FASTQ_DIR/${SRR}.fastq" ]]; then
    R1="$FASTQ_DIR/${SRR}.fastq"
    PAIRED=0
  elif [[ -f "$FASTQ_DIR/${SRR}.fastq.gz" ]]; then
    R1="$FASTQ_DIR/${SRR}.fastq.gz"
    PAIRED=0
  else
    log "ERROR: No FASTQ files found for $SRR"
    exit 1
  fi

  log "Aligning to mt reference with minimap2 (streaming mode)"
  log_timing "Starting minimap2 alignment"
  
  # Storage optimization: Stream alignment directly without intermediate SAM
  # minimap2 can read both compressed and uncompressed FASTQ files directly
  if [[ $PAIRED -eq 1 ]]; then
    # For paired-end: stream both files through minimap2 and directly to samtools sort
    log "Aligning paired-end reads: $(basename "$R1") and $(basename "$R2")"
    minimap2 -t "$THREADS" -ax sr "$ALIAS_REF" "$R1" "$R2" \
      | samtools sort -@ "$THREADS" -m 2G -T "$TMPDIR/sort_${SRR}" -o "$BAM_SORT"
  else
    # For single-end: same streaming approach
    log "Aligning single-end reads: $(basename "$R1")"
    minimap2 -t "$THREADS" -ax sr "$ALIAS_REF" "$R1" \
      | samtools sort -@ "$THREADS" -m 2G -T "$TMPDIR/sort_${SRR}" -o "$BAM_SORT"
  fi
  
  # Clean up FASTQ files immediately after alignment (free up NVMe space)
  FASTQ_SIZE=$(du -sh "$FASTQ_DIR" 2>/dev/null | cut -f1 || echo "unknown")
  log "Cleaning up FASTQ files ($FASTQ_SIZE) to free NVMe space"
  rm -rf "$FASTQ_DIR"
  
  # Clean up sort temp files
  rm -f "$TMPDIR/sort_${SRR}".* 2>/dev/null || true
  
  samtools index "$BAM_SORT"
  
  EXTRACT_MODE="fastq"
  log_timing "Completed FASTQ fallback process"
fi

# ---------- STEP 3: QC, variants, consensus --------------------------------
log "Computing depth"
log_timing "Starting QC and analysis phase"

# Dynamically detect the actual mitochondrial chromosome name in the BAM file
log "Detecting actual mitochondrial chromosome name in BAM file"
ACTUAL_MT_CHR=""
# Check common mitochondrial chromosome names in order of preference
for chr_name in "chrM" "MT" "M" "chrMT" "NC_010339.1" "NC_005089.1" "J01415.2" "mitochondrion_genome" "mitochondrion"; do
  if samtools idxstats "$BAM_SORT" | grep -q "^${chr_name}[[:space:]]"; then
    ACTUAL_MT_CHR="$chr_name"
    log "Detected mitochondrial chromosome: $ACTUAL_MT_CHR"
    break
  fi
done

if [[ -z "$ACTUAL_MT_CHR" ]]; then
  log_error "Could not detect mitochondrial chromosome in BAM file"
  log_error "Available chromosomes:"
  samtools idxstats "$BAM_SORT" | head -10 >&2
  exit 1
fi

samtools depth -aa -r "$ACTUAL_MT_CHR" "$BAM_SORT" > "$OUTDIR/${SRR}.depth.tsv"
samtools flagstat "$BAM_SORT" > "$OUTDIR/logs/${SRR}.flagstat.txt"
samtools idxstats "$BAM_SORT" > "$OUTDIR/logs/${SRR}.idxstats.txt"
log_timing "Completed depth and stats computation"

log "Calling variants (bcftools mpileup+call)"
log_timing "Starting variant calling"

# Ensure reference chromosome name matches the BAM chromosome name for variant calling
VARIANT_REF="$ALIAS_REF"
if [[ "$ACTUAL_MT_CHR" != "chrM" ]]; then
  # Create a temporary reference with the correct chromosome name
  VARIANT_REF="$OUTDIR/tmp/ref_${ACTUAL_MT_CHR}.fasta"
  log "Creating reference with matching chromosome name: $ACTUAL_MT_CHR"
  sed "1s/^>.*/>$ACTUAL_MT_CHR/" "$REF" > "$VARIANT_REF"
  samtools faidx "$VARIANT_REF"
fi

bcftools mpileup -f "$VARIANT_REF" -Ou "$BAM_SORT" \
  | bcftools call -mv -Ob -o "$OUTDIR/vcf/${SRR}.variants.bcf"
bcftools index "$OUTDIR/vcf/${SRR}.variants.bcf"
bcftools view "$OUTDIR/vcf/${SRR}.variants.bcf" -Oz -o "$OUTDIR/vcf/${SRR}.variants.vcf.gz"
bcftools index "$OUTDIR/vcf/${SRR}.variants.vcf.gz"
log_timing "Completed variant calling"

log "Building consensus (header = accession ID)"
log_timing "Starting consensus generation"
# Write consensus, then force header to be exactly >$SRR
bcftools consensus -f "$VARIANT_REF" "$OUTDIR/vcf/${SRR}.variants.bcf" > "$OUTDIR/consensus/${SRR}.consensus.fasta"
sed -i "1s/^>.*/>${SRR}/" "$OUTDIR/consensus/${SRR}.consensus.fasta"
log_timing "Completed consensus generation"

# ---------- FINAL CLEANUP --------------------------------------------------
log "Performing final cleanup of temporary files"
TEMP_SIZE_BEFORE=$(du -sh "$TMPDIR" 2>/dev/null | cut -f1 || echo "0")

# Clean up any remaining temporary files for this SRR
find "$TMPDIR" -name "*${SRR}*" -type f -delete 2>/dev/null || true
find "$TMPDIR" -name "fasterq.tmp*" -type f -delete 2>/dev/null || true

# Clean up SRR-specific directories
find "$TMPDIR" -name "*${SRR}*" -type d -exec rm -rf {} + 2>/dev/null || true

# Clean up empty directories recursively
find "$TMPDIR" -type d -empty -delete 2>/dev/null || true

# If TMPDIR was created specifically for this job (contains SRR in path), remove it entirely
if [[ "$TMPDIR" == *"${SRR}"* && -d "$TMPDIR" ]]; then
    log "Removing job-specific temporary directory: $TMPDIR"
    rm -rf "$TMPDIR" 2>/dev/null || true
    TEMP_SIZE_AFTER="0 (directory removed)"
else
    TEMP_SIZE_AFTER=$(du -sh "$TMPDIR" 2>/dev/null | cut -f1 || echo "0")
fi

log "Temporary storage cleanup: $TEMP_SIZE_BEFORE -> $TEMP_SIZE_AFTER"

# ---------- PIPELINE COMPLETION SUMMARY ------------------------------------
END_TIME=$(date +%s)
END_TIME_READABLE=$(date +'%F %T')
TOTAL_ELAPSED=$((END_TIME - START_TIME))
TOTAL_HOURS=$((TOTAL_ELAPSED / 3600))
TOTAL_MINUTES=$(((TOTAL_ELAPSED % 3600) / 60))
TOTAL_SECONDS=$((TOTAL_ELAPSED % 60))

# Calculate final output sizes
BAM_SIZE=$(stat -c%s "$BAM_SORT" 2>/dev/null | numfmt --to=iec || echo "unknown")
VCF_SIZE=$(stat -c%s "$OUTDIR/vcf/${SRR}.variants.vcf.gz" 2>/dev/null | numfmt --to=iec || echo "unknown")
CONSENSUS_SIZE=$(stat -c%s "$OUTDIR/consensus/${SRR}.consensus.fasta" 2>/dev/null | numfmt --to=iec || echo "unknown")

log "=========================================="
log "PIPELINE COMPLETED for $SRR"
log "End time: $END_TIME_READABLE"
log "Extraction mode: $EXTRACT_MODE"
log "Output sizes: BAM=$BAM_SIZE, VCF=$VCF_SIZE, Consensus=$CONSENSUS_SIZE"
printf "[$(date +'%F %T')] [$SRR] TOTAL PROCESSING TIME: %02d:%02d:%02d\n" "$TOTAL_HOURS" "$TOTAL_MINUTES" "$TOTAL_SECONDS" >&2
log "=========================================="
