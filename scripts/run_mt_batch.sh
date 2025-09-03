#!/usr/bin/env bash
set -euo pipefail

# run_mt_batch.sh - Wrapper script to run mt_batch.sh with proper micromamba environment
# Usage: bash run_mt_batch.sh <srr_list.txt> <mt_ref.fasta> <outdir> [--threads N] [--jobs P] [--resume] [--dry-run]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Colors for output
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
NC='\033[0m'

log_info() { echo -e "${BLUE}[INFO]${NC} $*"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $*"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }

# Check if micromamba is available
if ! command -v micromamba >/dev/null 2>&1; then
    echo "ERROR: micromamba not found. Please install micromamba first."
    exit 1
fi

# Check if mito_pipeline environment exists
if ! micromamba env list | grep -q "mito_pipeline"; then
    echo "ERROR: mito_pipeline environment not found."
    echo "Please create it with:"
    echo "  micromamba create -n mito_pipeline sra-tools minimap2 samtools bcftools"
    exit 1
fi

log_info "Activating mito_pipeline environment..."

# Initialize micromamba for this shell
eval "$(micromamba shell hook --shell bash)"

# Activate the environment
micromamba activate mito_pipeline

# Verify tools are available
log_info "Verifying required tools..."
for tool in fastq-dump fasterq-dump sam-dump prefetch minimap2 samtools bcftools; do
    if command -v "$tool" >/dev/null 2>&1; then
        log_success "$tool: $(which "$tool")"
    else
        echo "ERROR: $tool not found in mito_pipeline environment"
        exit 1
    fi
done

# Show tool versions
log_info "Tool versions:"
echo "  SRA Toolkit: $(fasterq-dump --version 2>&1 | head -1)"
echo "  minimap2: $(minimap2 --version 2>&1 | head -1)"
echo "  samtools: $(samtools --version | head -1)"
echo "  bcftools: $(bcftools --version | head -1)"
echo

# Run the actual batch script
log_info "Starting mt_batch.sh with environment activated..."
exec bash "$SCRIPT_DIR/mt_batch.sh" "$@"
