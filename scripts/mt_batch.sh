#!/usr/bin/env bash
set -euo pipefail

# mt_batch.sh — safe parallel runner for mt_pipeline.sh
# Usage:
#   bash mt_batch.sh <srr_list.txt> <mt_ref.fasta> <outdir> [--threads N] [--jobs P] [--resume] [--dry-run]

if [[ $# -lt 3 ]]; then
  echo "Usage: $0 <srr_list.txt> <mt_ref.fasta> <outdir> [--threads N] [--jobs P] [--resume] [--dry-run]" >&2
  exit 2
fi

LIST="$1"; shift
REF="$1"; shift
OUTDIR="$1"; shift

THREADS=8
JOBS=2
RESUME=0
DRYRUN=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --threads) THREADS="${2:-8}"; shift 2;;
    --jobs)    JOBS="${2:-2}"; shift 2;;
    --resume)  RESUME=1; shift;;
    --dry-run) DRYRUN=1; shift;;
    *) echo "Unknown option: $1" >&2; exit 2;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PIPELINE="${SCRIPT_DIR}/mt_pipeline.sh"
if [[ ! -x "$PIPELINE" ]]; then
  echo "ERROR: mt_pipeline.sh not found or not executable at: $PIPELINE" >&2
  exit 1
fi

mkdir -p "$OUTDIR"/{logs,tmp,bam,vcf,consensus,fastq}
SUMMARY="$OUTDIR/run_summary.tsv"
LOCKFILE="$OUTDIR/tmp/summary.lock"

# ----- helpers -----
have_flock=0
command -v flock >/dev/null 2>&1 && have_flock=1

append_summary() {
  # args: SRR Mode ExitStatus ElapsedSec BAM_Bytes Reads MeanDepth
  if [[ $have_flock -eq 1 ]]; then
    flock "$LOCKFILE" bash -c "printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \"$@\" >> '$SUMMARY'"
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

  echo "[$(date +'%F %T')] [$SRR] START (threads=$THREADS)"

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
  if ! bash "$PIPELINE" "$SRR" "$REF" "$OUTDIR" "$THREADS"; then
    exit_code=$?
  else
    exit_code=0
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
  echo "[$(date +'%F %T')] [$SRR] DONE (mode=$mode exit=$exit_code elapsed=${elapsed}s)"
}

# export for subshells (not strictly needed with pure bash here, but harmless)
export -f run_one append_summary summary_has_srr
export OUTDIR REF THREADS RESUME DRYRUN SUMMARY LOCKFILE

# header (once)
[[ -f "$SUMMARY" ]] || printf "SRR\tMode\tExitStatus\tElapsedSec\tBAM_Bytes\tReads\tMeanDepth\n" > "$SUMMARY"

echo "Starting batch: LIST=$LIST  REF=$REF  OUTDIR=$OUTDIR  THREADS=$THREADS  JOBS=$JOBS  RESUME=$RESUME  DRYRUN=$DRYRUN"

# ----- simple semaphore for parallelism -----
# Create JOBS tokens in a fifo; each background job takes one token and returns it at end.
fifo="$OUTDIR/tmp/.mt_batch.fifo"
rm -f "$fifo"; mkfifo "$fifo"
exec 9<>"$fifo"
rm -f "$fifo"
for ((i=0; i<JOBS; i++)); do echo >&9; done

# Read SRRs safely and spawn jobs
while IFS= read -r SRR; do
  [[ -z "$SRR" ]] && continue
  read -u 9  # take a token
  {
    run_one "$SRR" || true
    echo >&9      # return token
  } &
done < <(parse_srrs)

wait
exec 9>&- 9<&-

echo "All done. Summary at: $SUMMARY"
