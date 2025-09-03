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

# Debug function for troubleshooting
debug_micromamba() {
    log_info "Debugging micromamba setup..."
    echo "  micromamba version: $(micromamba --version 2>/dev/null || echo 'ERROR')"
    echo "  micromamba location: $(which micromamba 2>/dev/null || echo 'NOT FOUND')"
    
    # Handle MAMBA_ROOT_PREFIX safely - avoid using it in parameter expansion
    if [[ -v MAMBA_ROOT_PREFIX ]]; then
        echo "  MAMBA_ROOT_PREFIX: $MAMBA_ROOT_PREFIX"
    else
        echo "  MAMBA_ROOT_PREFIX: NOT SET"
    fi
    
    echo "  Available environments:"
    micromamba env list 2>/dev/null || echo "    ERROR: Cannot list environments"
    echo "  Home directory: $HOME"
    echo "  Current user: $(whoami)"
    echo "  Disk space in home: $(df -h "$HOME" 2>/dev/null | tail -1 || echo 'ERROR')"
    
    # Show environment variables that might be relevant
    echo "  PATH: $PATH"
    echo "  Shell: $0"
}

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
    log_info "This may take a few minutes to download and install packages..."
    
    # Create environment with all required packages
    log_info "Running: micromamba create -n mito_pipeline -c conda-forge -c bioconda -y sra-tools minimap2 samtools bcftools pigz curl wget gzip"
    
    if micromamba create -n mito_pipeline -c conda-forge -c bioconda -y \
        sra-tools \
        minimap2 \
        samtools \
        bcftools \
        pigz \
        curl \
        wget \
        gzip 2>&1; then
        log_success "mito_pipeline environment created successfully"
        
        # Verify the environment was actually created
        if micromamba env list 2>/dev/null | grep -q "mito_pipeline"; then
            log_success "Environment verification passed"
        else
            log_error "Environment created but not found in environment list"
            exit 1
        fi
    else
        log_error "Failed to create mito_pipeline environment"
        log_info "This could be due to:"
        log_info "  1. Network connectivity issues"
        log_info "  2. Insufficient disk space"
        log_info "  3. Permission issues"
        log_info ""
        log_info "You can try manually:"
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
log_info "Initializing micromamba shell hook..."
HOOK_OUTPUT=$(micromamba shell hook --shell bash 2>&1)
if [[ $? -eq 0 ]]; then
    # Temporarily disable strict mode for hook evaluation
    set +u
    eval "$HOOK_OUTPUT"
    set -u
    log_success "Micromamba shell hook initialized"
else
    log_error "Failed to initialize micromamba shell hook"
    echo "Hook output: $HOOK_OUTPUT"
    debug_micromamba
    exit 1
fi

# Check if mito_pipeline environment exists, create if not
if ! micromamba env list 2>/dev/null | grep -q "mito_pipeline"; then
    log_warn "mito_pipeline environment not found, creating automatically..."
    create_mito_environment
else
    log_info "Found existing mito_pipeline environment"
fi

log_info "Activating mito_pipeline environment..."

# Activate the environment with error handling
if ! micromamba activate mito_pipeline 2>/dev/null; then
    log_error "Failed to activate mito_pipeline environment"
    debug_micromamba
    log_info "Attempting to recreate the environment..."
    
    # Remove potentially corrupted environment
    micromamba env remove -n mito_pipeline -y 2>/dev/null || true
    
    # Recreate environment
    create_mito_environment
    
    # Try activation again
    if ! micromamba activate mito_pipeline; then
        log_error "Still cannot activate environment after recreation"
        debug_micromamba
        log_error "Please check micromamba installation and try manually:"
        log_info "  micromamba create -n mito_pipeline -c conda-forge -c bioconda sra-tools minimap2 samtools bcftools pigz"
        log_info "  micromamba activate mito_pipeline"
        exit 1
    fi
fi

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
