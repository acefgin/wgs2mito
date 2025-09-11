#!/usr/bin/env bash
set -euo pipefail

# mt_coordinator.sh — safe parallel runner for mt_processor.sh with enhanced debugging
# Usage:
#   bash mt_coordinator.sh <srr_list.txt> <mt_ref.fasta> <outdir> [--threads N] [--jobs P] [--resume] [--dry-run] [--debug]

# Load process monitoring utilities
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "$SCRIPT_DIR/process_monitor.sh" ]]; then
    source "$SCRIPT_DIR/process_monitor.sh"
    MONITORING_AVAILABLE=true
else
    echo "WARNING: process_monitor.sh not found - enhanced debugging disabled"
    MONITORING_AVAILABLE=false
    # Fallback logging functions
    log_info() { echo "[INFO] $*" >&2; }
    log_warn() { echo "[WARN] $*" >&2; }
    log_error() { echo "[ERROR] $*" >&2; }
fi

if [[ $# -lt 3 ]]; then
  echo "Usage: $0 <srr_list.txt> <mt_ref.fasta> <outdir> [--threads N] [--jobs P] [--resume] [--dry-run]" >&2
  exit 2
fi

LIST="$1"; shift
REF="$1"; shift
OUTDIR="$1"; shift

# AWS m7gd.2xlarge optimized defaults (8 vCPUs, 32GB RAM)
THREADS=4  # 4 threads per job allows 2 jobs to use all 8 vCPUs
JOBS=2     # Start conservative, can increase to 4 for I/O bound workloads
RESUME=0
DRYRUN=0
DEBUG=0    # Enhanced debugging mode

# Create flags to track if user specified threads/jobs
USER_SPECIFIED_THREADS=0
USER_SPECIFIED_JOBS=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --threads) 
      THREADS="${2:-8}"
      USER_SPECIFIED_THREADS=1
      shift 2
      ;;
    --jobs)    
      JOBS="${2:-2}"
      USER_SPECIFIED_JOBS=1
      shift 2
      ;;
    --resume)  RESUME=1; shift;;
    --dry-run) DRYRUN=1; shift;;
    --debug)   DEBUG=1; shift;;
    *) echo "Unknown option: $1" >&2; exit 2;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PIPELINE="${SCRIPT_DIR}/mt_processor.sh"
if [[ ! -x "$PIPELINE" ]]; then
  echo "ERROR: mt_processor.sh not found or not executable at: $PIPELINE" >&2
  exit 1
fi

mkdir -p "$OUTDIR"/{logs,tmp,bam,vcf,consensus}
# Note: fastq directory removed - FASTQ files will be stored in temporary locations only

# AWS m7gd.2xlarge: Use local NVMe SSD for high-speed temporary operations
# Check for user-specified mount point first, then fallback options
LOCAL_NVME=""
for nvme_path in "/mnt/data" "/mnt" "/tmp"; do
  if [[ -d "$nvme_path" && -w "$nvme_path" ]]; then
    # Check if it's actually high-performance storage
    fs_type=$(df -T "$nvme_path" | tail -1 | awk '{print $2}')
    device_info=$(df "$nvme_path" | tail -1 | awk '{print $1}')
    available_space_gb=$(df -BG "$nvme_path" | tail -1 | awk '{print int($4)}')
    
    # Prefer /mnt/data (user-specified NVMe mount) or detect NVMe devices
    if [[ "$nvme_path" == "/mnt/data" ]] || [[ "$device_info" =~ nvme ]] || [[ "$fs_type" =~ ^(xfs|ext4)$ && $(stat -f -c %a "$nvme_path") -gt 1000000 ]]; then
      # Check if we have enough space for batch processing (estimate 100GB per concurrent job)
      required_space_gb=$((JOBS * 100))
      if [[ $available_space_gb -lt $required_space_gb ]]; then
        echo "WARNING: Limited NVMe space ($available_space_gb GB available, $required_space_gb GB recommended for $JOBS jobs)"
        echo "Consider reducing --jobs parameter or increasing storage"
      fi
      
      LOCAL_NVME="$nvme_path/mt_batch_$$"
      mkdir -p "$LOCAL_NVME"
      echo "Using local NVMe storage for temporary files: $LOCAL_NVME (device: $device_info, fs: $fs_type, available: ${available_space_gb}GB)"
      
      # Performance hint based on filesystem
      if [[ "$fs_type" == "ext4" ]]; then
        echo "  💡 Note: XFS filesystem provides 15-30% better performance for genomics workloads"
      elif [[ "$fs_type" == "xfs" ]]; then
        echo "  ✓ Optimized XFS filesystem detected"
      fi
      break
    fi
  fi
done

SUMMARY="$OUTDIR/run_summary.tsv"
LOCKFILE="${LOCAL_NVME:-$OUTDIR/tmp}/summary.lock"

# ----- helpers -----
have_flock=0
command -v flock >/dev/null 2>&1 && have_flock=1

append_summary() {
  # args: SRR Mode ExitStatus ElapsedSec BAM_Bytes Reads MeanDepth
  if [[ $have_flock -eq 1 ]]; then
    flock "$LOCKFILE" bash -c "printf '%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\n' \"\$@\" >> \"$SUMMARY\""
  else
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$@" >> "$SUMMARY"
  fi
}

summary_has_srr() {
  grep -q -E "^${1}[[:space:]]" "$SUMMARY" 2>/dev/null || return 1
}

# sanitize line -> SRR (first field), ignore comments/blanks, strip CR if present
parse_srrs() {
  # remove CR (\r) to avoid Windows line-endings issues
  sed $'s/\r$//' "$LIST" \
  | sed -e 's/[[:space:]]*#.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' \
  | awk 'NF{print $1}'
}

run_one() {
  local SRR="$1"
  local LOG="$OUTDIR/logs/${SRR}.log"
  local BAM="$OUTDIR/bam/${SRR}.mt.sorted.bam"
  local DEPTH_TSV="$OUTDIR/${SRR}.depth.tsv"
  
  # Export environment variables for pipeline.sh
  export PREFETCH_MAX_SIZE="100G"  # Allow very large SRA files (must use "G" not "GB")
  
  # Enhanced logging with process tracking
  log_info "[$SRR] START (threads=$THREADS, PID=$$)"
  
  # Set current SRR for process monitoring
  export CURRENT_SRR="$SRR"

  # resume: if BAM exists & summary already has line, skip
  if [[ $RESUME -eq 1 && -s "$BAM" ]]; then
    if summary_has_srr "$SRR"; then
      echo "[$(date +'%F %T')] [$SRR] SKIP (already summarized)"
      return 0
    fi
    # summarize existing
    local bam_bytes reads mean_depth
    bam_bytes=$(stat -c%s "$BAM" 2>/dev/null || echo "NA")
    if command -v samtools >/dev/null 2>&1; then
      reads=$(samtools view -c "$BAM" 2>/dev/null || echo "NA")
    else reads="NA"; fi
    if [[ -f "$DEPTH_TSV" ]]; then
      mean_depth=$(awk '{s+=$3; n++} END{if(n>0) printf("%.2f", s/n); else print "NA"}' "$DEPTH_TSV" 2>/dev/null || echo "NA")
    else mean_depth="NA"; fi
    append_summary "$SRR" "skipped-existing" 0 0 "$bam_bytes" "$reads" "$mean_depth"
    echo "[$(date +'%F %T')] [$SRR] SKIPPED-EXISTING"
    return 0
  fi

  if [[ $DRYRUN -eq 1 ]]; then
    echo "[DRY-RUN] $PIPELINE \"$SRR\" \"$REF\" \"$OUTDIR\" \"$THREADS\""
    return 0
  fi

  local start_ts end_ts elapsed exit_code mode bam_bytes="NA" reads="NA" mean_depth="NA"
  start_ts=$(date +%s)
  
  # AWS m7gd.2xlarge: Set TMPDIR to local NVMe if available for this job
  local job_tmpdir="$OUTDIR/tmp"
  if [[ -n "$LOCAL_NVME" ]]; then
    job_tmpdir="$LOCAL_NVME/${SRR}_tmp"
    mkdir -p "$job_tmpdir"
    export TMPDIR="$job_tmpdir"
    log_info "[$SRR] Using NVMe temp directory: $job_tmpdir"
  fi
  
  # Register process for monitoring
  if [[ "$MONITORING_AVAILABLE" == "true" ]]; then
    register_process "$SRR" "$$" "mt_processor.sh" "$LOG"
  fi
  
  # Enhanced process execution with monitoring
  log_info "[$SRR] Executing pipeline: $PIPELINE"
  
  # Start background progress monitoring if available
  local monitor_pid=""
  if [[ "$MONITORING_AVAILABLE" == "true" && "$DEBUG" == "1" ]]; then
    monitor_fasterq_progress "$SRR" "$job_tmpdir" "$LOG" &
    monitor_pid=$!
    log_info "[$SRR] Started progress monitor (PID: $monitor_pid)"
  fi
  
  # Execute the pipeline with enhanced error handling
  if ! bash "$PIPELINE" "$SRR" "$REF" "$OUTDIR" "$THREADS" 2>&1 | tee -a "$LOG"; then
    exit_code=$?
    log_error "[$SRR] Pipeline failed with exit code: $exit_code"
    
    # Capture additional debugging info on failure
    if [[ "$DEBUG" == "1" ]]; then
      log_error "[$SRR] Debugging information:"
      log_error "[$SRR] Current processes:"
      ps aux | grep -E "(fasterq-dump|sam-dump|minimap2|samtools)" | grep "$SRR" || true
      
      log_error "[$SRR] Disk usage in temp directory:"
      if [[ -d "$job_tmpdir" ]]; then
        du -sh "$job_tmpdir"/* 2>/dev/null | head -10 || true
      fi
      
      log_error "[$SRR] Recent log entries:"
      tail -20 "$LOG" 2>/dev/null || true
    fi
  else
    exit_code=0
    log_info "[$SRR] Pipeline completed successfully"
  fi
  
  # Stop progress monitoring
  if [[ -n "$monitor_pid" ]]; then
    kill "$monitor_pid" 2>/dev/null || true
    wait "$monitor_pid" 2>/dev/null || true
  fi
  
  # Enhanced cleanup with better error handling
  if [[ -n "$LOCAL_NVME" && -d "$job_tmpdir" ]]; then
    local temp_size=$(du -sh "$job_tmpdir" 2>/dev/null | cut -f1 || echo "0")
    log_info "[$SRR] Cleaning up job-specific temp directory ($temp_size): $job_tmpdir"
    
    # Check for active processes before cleanup
    local active_procs=$(pgrep -f "$SRR" 2>/dev/null | wc -l)
    [[ -z "$active_procs" ]] && active_procs=0
    if [[ $active_procs -gt 0 ]]; then
      log_warn "[$SRR] Warning: $active_procs processes still running for this SRR"
      if [[ "$DEBUG" == "1" ]]; then
        pgrep -f "$SRR" -l 2>/dev/null || true
      fi
    fi
    
    # Safe removal with retry
    local cleanup_attempts=0
    while [[ -d "$job_tmpdir" && $cleanup_attempts -lt 3 ]]; do
      rm -rf "$job_tmpdir" 2>/dev/null || true
      if [[ -d "$job_tmpdir" ]]; then
        cleanup_attempts=$((cleanup_attempts + 1))
        log_warn "[$SRR] Cleanup attempt $cleanup_attempts failed, retrying..."
        sleep 2
      fi
    done
    
    if [[ -d "$job_tmpdir" ]]; then
      log_error "[$SRR] Failed to clean up temp directory after 3 attempts"
      if [[ "$DEBUG" == "1" ]]; then
        log_error "[$SRR] Remaining files:"
        ls -la "$job_tmpdir" 2>/dev/null | head -10 || true
      fi
    fi
    
    # Also clean up any remaining files in the parent LOCAL_NVME directory for this SRR
    find "$LOCAL_NVME" -name "*${SRR}*" -type f -delete 2>/dev/null || true
    find "$LOCAL_NVME" -name "*${SRR}*" -type d -exec rm -rf {} + 2>/dev/null || true
  fi
  
  # Unregister process from monitoring
  if [[ "$MONITORING_AVAILABLE" == "true" ]]; then
    unregister_process "$SRR" "$exit_code"
  fi
  end_ts=$(date +%s)
  elapsed=$(( end_ts - start_ts ))

  # mode from log tail
  mode="unknown"
  if [[ -s "$LOG" ]]; then
    mode=$(tac "$LOG" | grep -m1 -oE 'Mode=[A-Za-z0-9._-]+' | cut -d= -f2 || true)
    [[ -z "$mode" ]] && mode="unknown"
  fi

  if [[ -f "$BAM" ]]; then
    bam_bytes=$(stat -c%s "$BAM" 2>/dev/null || echo "NA")
    if command -v samtools >/dev/null 2>&1; then
      reads=$(samtools view -c "$BAM" 2>/dev/null || echo "NA")
    fi
    if [[ -f "$DEPTH_TSV" ]]; then
      mean_depth=$(awk '{s+=$3; n++} END{if(n>0) printf("%.2f", s/n); else print "NA"}' "$DEPTH_TSV" 2>/dev/null || echo "NA")
    fi
  fi

  append_summary "$SRR" "$mode" "$exit_code" "$elapsed" "$bam_bytes" "$reads" "$mean_depth"
  
  # Clean up BAM files immediately after successful processing to save space
  if [[ $exit_code -eq 0 ]] && [[ -f "$BAM" ]]; then
    # Get BAM file size before deletion for reporting
    local bam_size=$(du -h "$BAM" 2>/dev/null | cut -f1 || echo "unknown")
    local bai_size="0"
    if [[ -f "${BAM}.bai" ]]; then
      bai_size=$(du -h "${BAM}.bai" 2>/dev/null | cut -f1 || echo "0")
    fi
    
    echo "[$(date +'%F %T')] [$SRR] Cleaning up BAM files to save space..."
    echo "[$(date +'%F %T')] [$SRR]   Removing: $(basename "$BAM") ($bam_size)"
    rm -f "$BAM" 2>/dev/null || true
    
    if [[ -f "${BAM}.bai" ]]; then
      echo "[$(date +'%F %T')] [$SRR]   Removing: $(basename "${BAM}.bai") ($bai_size)"
      rm -f "${BAM}.bai" 2>/dev/null || true
    fi
    
    echo "[$(date +'%F %T')] [$SRR] ✓ BAM cleanup completed (freed $bam_size + $bai_size)"
  elif [[ $exit_code -ne 0 ]]; then
    echo "[$(date +'%F %T')] [$SRR] Skipping BAM cleanup due to processing failure"
  fi
  
  echo "[$(date +'%F %T')] [$SRR] DONE (mode=$mode exit=$exit_code elapsed=${elapsed}s)"
}

# export for subshells (not strictly needed with pure bash here, but harmless)
export -f run_one append_summary summary_has_srr
export OUTDIR REF THREADS RESUME DRYRUN SUMMARY LOCKFILE LOCAL_NVME

# AWS m7gd.2xlarge: Memory management - estimate memory per job
TOTAL_RAM_GB=32
SYSTEM_RESERVE_GB=4
AVAILABLE_RAM_GB=$((TOTAL_RAM_GB - SYSTEM_RESERVE_GB))
RAM_PER_JOB_GB=$((AVAILABLE_RAM_GB / JOBS))
echo "Resource allocation: ${JOBS} jobs × ${THREADS} threads × ~${RAM_PER_JOB_GB}GB RAM per job"

# header (once)
[[ -f "$SUMMARY" ]] || printf "SRR\tMode\tExitStatus\tElapsedSec\tBAM_Bytes\tReads\tMeanDepth\n" > "$SUMMARY"

# AWS m7gd.2xlarge: Intelligent job scaling based on workload and storage
TOTAL_SRRS=$(parse_srrs | wc -l)

# Storage-aware job scaling
if [[ -n "$LOCAL_NVME" ]]; then
  NVME_AVAILABLE_GB=$(df -BG "$LOCAL_NVME" | tail -1 | awk '{print int($4)}')
  # Each job needs ~100GB for large samples, 50GB for typical samples
  MAX_STORAGE_JOBS=$((NVME_AVAILABLE_GB / 75))  # Conservative estimate
  
  if [[ $MAX_STORAGE_JOBS -lt $JOBS ]]; then
    echo "Storage constraint: Reducing jobs from $JOBS to $MAX_STORAGE_JOBS (${NVME_AVAILABLE_GB}GB available)"
    JOBS=$MAX_STORAGE_JOBS
    [[ $JOBS -lt 1 ]] && JOBS=1
  fi
fi

# We already tracked if user specified threads/jobs during argument parsing

# Workload-based scaling - only apply if user didn't specify threads/jobs
if [[ $USER_SPECIFIED_THREADS -eq 0 && $USER_SPECIFIED_JOBS -eq 0 ]]; then
  if [[ $TOTAL_SRRS -lt 10 ]]; then
    # For small batches, use more threads per job
    THREADS=6; JOBS=1
    echo "Small batch detected ($TOTAL_SRRS samples): Using 1 job with 6 threads (auto-configured)"
  elif [[ $TOTAL_SRRS -gt 50 ]]; then
    # For large batches, optimize for throughput but respect storage limits
    THREADS=2
    [[ $JOBS -gt 4 ]] && JOBS=4  # Cap at 4 for large batches
    echo "Large batch detected ($TOTAL_SRRS samples): Using $JOBS jobs with $THREADS threads each (auto-configured)"
  fi
else
  echo "Using user-specified settings: $JOBS jobs with $THREADS threads each"
fi

echo "Final configuration: $JOBS parallel jobs, $THREADS threads per job"

# Check NVMe space before starting batch
if [[ -n "$LOCAL_NVME" ]]; then
  NVME_FREE_GB=$(df -BG "$LOCAL_NVME" | tail -1 | awk '{print int($4)}')
  ESTIMATED_NEED_GB=$((JOBS * 100))  # Estimate 100GB per concurrent job
  
  echo "NVMe storage check:"
  echo "  Available: ${NVME_FREE_GB}GB"
  echo "  Estimated need: ${ESTIMATED_NEED_GB}GB (${JOBS} jobs × ~100GB each)"
  
  if [[ $NVME_FREE_GB -lt $ESTIMATED_NEED_GB ]]; then
    echo "WARNING: Limited NVMe space! Consider:"
    echo "  - Reducing --jobs to $((NVME_FREE_GB / 100))"
    echo "  - Or freeing up space on /mnt/data"
    echo "  - Current free space: ${NVME_FREE_GB}GB"
  else
    echo "✓ Sufficient NVMe space for batch processing"
  fi
  echo
fi

# Enhanced cleanup function with process-aware safety
cleanup_nvme() {
  log_info "Initiating NVMe cleanup process"
  
  if [[ "$MONITORING_AVAILABLE" == "true" ]]; then
    log_info "Using safe cleanup with process monitoring"
    # Use enhanced safe cleanup that waits for processes
    if ! safe_cleanup "$LOCAL_NVME" 1800 false; then
      log_error "Safe cleanup failed - some processes may still be running"
      
      if [[ "$DEBUG" == "1" ]]; then
        log_error "Attempting force cleanup in debug mode"
        safe_cleanup "$LOCAL_NVME" 60 true
      else
        log_error "Skipping cleanup to avoid data corruption"
        log_error "Manual cleanup may be required: $LOCAL_NVME"
        return 1
      fi
    fi
  else
    # Fallback cleanup without process monitoring
    log_warn "Using basic cleanup (process monitoring unavailable)"
    
    if [[ -n "$LOCAL_NVME" && -d "$LOCAL_NVME" ]]; then
      local nvme_size=$(du -sh "$LOCAL_NVME" 2>/dev/null | cut -f1 || echo "unknown")
      log_info "Cleaning up local NVMe temporary directory ($nvme_size): $LOCAL_NVME"
      
      # Check for any running processes first
      local running_jobs=$(pgrep -f "mt_processor.sh\|fasterq-dump\|minimap2" 2>/dev/null | wc -l || echo "0")
      if [[ $running_jobs -gt 0 ]]; then
        log_warn "Warning: $running_jobs processes still running - cleanup may be unsafe"
        if [[ "$DEBUG" != "1" ]]; then
          log_warn "Skipping cleanup to avoid interrupting active processes"
          return 1
        fi
      fi
      
      # First try to clean up any remaining job-specific directories
      find "$LOCAL_NVME" -maxdepth 1 -type d -name "*_tmp" -exec rm -rf {} + 2>/dev/null || true
      
      # Then remove the entire LOCAL_NVME directory
      rm -rf "$LOCAL_NVME" 2>/dev/null || true
      
      # Verify cleanup
      if [[ -d "$LOCAL_NVME" ]]; then
        log_error "Could not completely remove $LOCAL_NVME - some files may remain"
        if [[ "$DEBUG" == "1" ]]; then
          ls -la "$LOCAL_NVME" 2>/dev/null | head -10 || true
        fi
      else
        log_info "✓ Successfully cleaned up NVMe temporary directory"
      fi
    fi
  fi
}

# Enhanced signal handling
cleanup_on_signal() {
  local signal="$1"
  log_warn "Received signal $signal - initiating graceful shutdown"
  
  # Give processes time to complete current operations
  log_info "Waiting 30 seconds for processes to complete current operations..."
  sleep 30
  
  cleanup_nvme
  exit 1
}

# Set up signal handlers
trap 'cleanup_on_signal TERM' TERM
trap 'cleanup_on_signal INT' INT
trap cleanup_nvme EXIT

# Handle reference path with spaces by quoting it
REF_QUOTED="$REF"
echo "Starting batch: LIST=$LIST  REF=\"$REF_QUOTED\"  OUTDIR=$OUTDIR  THREADS=$THREADS  JOBS=$JOBS  RESUME=$RESUME  DRYRUN=$DRYRUN"
echo "Total samples to process: $TOTAL_SRRS"

# ----- simple semaphore for parallelism -----
# Create JOBS tokens in a fifo; each background job takes one token and returns it at end.
fifo="$OUTDIR/tmp/.mt_batch.fifo"
rm -f "$fifo"; mkfifo "$fifo"
exec 9<>"$fifo"
rm -f "$fifo"
for ((i=0; i<JOBS; i++)); do echo >&9; done

# Enhanced job spawning with monitoring
log_info "Starting batch processing with $JOBS parallel jobs"
if [[ "$DEBUG" == "1" ]]; then
  log_info "Debug mode enabled - enhanced monitoring active"
fi

# Resource monitoring in background if available
if [[ "$MONITORING_AVAILABLE" == "true" && "$DEBUG" == "1" ]]; then
  {
    while true; do
      sleep 300  # Monitor every 5 minutes
      monitor_resources "$LOCAL_NVME" 100
    done
  } &
  RESOURCE_MONITOR_PID=$!
fi

# Read SRRs safely and spawn jobs
JOB_COUNT=0
while IFS= read -r SRR; do
  [[ -z "$SRR" ]] && continue
  
  JOB_COUNT=$((JOB_COUNT + 1))
  log_info "Queuing job $JOB_COUNT/$TOTAL_SRRS: $SRR"
  
  read -u 9  # take a token
  {
    log_info "Starting job for $SRR"
    run_one "$SRR" || true
    log_info "Completed job for $SRR"
    echo >&9      # return token
  } &
done < <(parse_srrs)

log_info "All jobs queued, waiting for completion..."
wait
log_info "All jobs completed"

# Stop resource monitoring
if [[ -n "${RESOURCE_MONITOR_PID:-}" ]]; then
  kill "$RESOURCE_MONITOR_PID" 2>/dev/null || true
  wait "$RESOURCE_MONITOR_PID" 2>/dev/null || true
fi

exec 9>&- 9<&-

# Final cleanup report
if [[ -n "$LOCAL_NVME" ]]; then
  if [[ -d "$LOCAL_NVME" ]]; then
    remaining_size=$(du -sh "$LOCAL_NVME" 2>/dev/null | cut -f1 || echo "0")
    echo "Remaining temporary files: $remaining_size in $LOCAL_NVME"
  else
    echo "✓ All temporary directories cleaned up"
  fi
fi

echo "All done. Summary at: $SUMMARY"
