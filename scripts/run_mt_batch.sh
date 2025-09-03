#!/usr/bin/env bash
set -euo pipefail

# run_mt_batch.sh - Wrapper script to run mt_batch.sh with automatic micromamba setup
# Usage: bash run_mt_batch.sh <srr_list.txt> <mt_ref.fasta> <outdir> [--threads N] [--jobs P] [--resume] [--dry-run]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Colors for output
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

log_info() { echo -e "${BLUE}[INFO]${NC} $*"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $*"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }

# Check for essential system requirements
check_system_requirements() {
    log_info "Checking system requirements..."
    
    # Check for essential tools
    local missing_tools=()
    
    if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
        missing_tools+=("curl or wget")
    fi
    
    if ! command -v tar >/dev/null 2>&1; then
        missing_tools+=("tar")
    fi
    
    if [[ ${#missing_tools[@]} -gt 0 ]]; then
        log_error "Missing essential system tools: ${missing_tools[*]}"
        log_info "Please install them first:"
        log_info "  Ubuntu/Debian: sudo apt update && sudo apt install -y curl wget tar"
        log_info "  CentOS/RHEL: sudo yum install -y curl wget tar"
        log_info "  Amazon Linux: sudo yum install -y curl wget tar"
        exit 1
    fi
    
    log_success "System requirements check passed"
}

# Function to install micromamba
install_micromamba() {
    log_info "Installing micromamba..."
    
    # Detect architecture
    ARCH=$(uname -m)
    case $ARCH in
        x86_64) ARCH_SUFFIX="64" ;;
        aarch64|arm64) ARCH_SUFFIX="aarch64" ;;
        *) log_error "Unsupported architecture: $ARCH"; exit 1 ;;
    esac
    
    # Download and install micromamba
    MICROMAMBA_URL="https://micro.mamba.pm/api/micromamba/linux-${ARCH_SUFFIX}/latest"
    INSTALL_DIR="$HOME/.local/bin"
    
    mkdir -p "$INSTALL_DIR"
    
    log_info "Downloading micromamba from $MICROMAMBA_URL..."
    if command -v curl >/dev/null 2>&1; then
        curl -Ls "$MICROMAMBA_URL" | tar -xvj -C "$INSTALL_DIR" --strip-components=1 bin/micromamba
    elif command -v wget >/dev/null 2>&1; then
        wget -qO- "$MICROMAMBA_URL" | tar -xvj -C "$INSTALL_DIR" --strip-components=1 bin/micromamba
    else
        log_error "Neither curl nor wget found. Please install one of them first."
        exit 1
    fi
    
    # Make sure it's executable
    chmod +x "$INSTALL_DIR/micromamba"
    
    # Add to PATH if not already there
    if [[ ":$PATH:" != *":$INSTALL_DIR:"* ]]; then
        export PATH="$INSTALL_DIR:$PATH"
        log_info "Added $INSTALL_DIR to PATH for this session"
        log_warn "Add 'export PATH=\"$INSTALL_DIR:\$PATH\"' to your ~/.bashrc or ~/.zshrc for permanent access"
    fi
    
    log_success "micromamba installed successfully to $INSTALL_DIR/micromamba"
}

# Function to create mito_pipeline environment
create_mito_environment() {
    log_info "Creating mito_pipeline environment with essential tools..."
    log_info "This may take a few minutes..."
    
    # Create environment with all required packages
    if micromamba create -n mito_pipeline -c conda-forge -c bioconda -y \
        sra-tools \
        minimap2 \
        samtools \
        bcftools \
        pigz \
        curl \
        wget \
        gzip; then
        log_success "mito_pipeline environment created successfully"
    else
        log_error "Failed to create mito_pipeline environment"
        log_info "You may need to run this manually:"
        log_info "  micromamba create -n mito_pipeline -c conda-forge -c bioconda sra-tools minimap2 samtools bcftools pigz"
        exit 1
    fi
}

echo "=========================================="
echo "MT Pipeline Auto-Setup & Batch Runner"
echo "=========================================="
echo

# Check system requirements first
check_system_requirements

# Check if micromamba is available, install if not
if ! command -v micromamba >/dev/null 2>&1; then
    log_warn "micromamba not found, installing automatically..."
    install_micromamba
fi

# Initialize micromamba for this shell
eval "$(micromamba shell hook --shell bash)"

# Check if mito_pipeline environment exists, create if not
if ! micromamba env list | grep -q "mito_pipeline"; then
    log_warn "mito_pipeline environment not found, creating automatically..."
    create_mito_environment
fi

log_info "Activating mito_pipeline environment..."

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
