#!/usr/bin/env bash
set -euo pipefail

# mt_setup.sh - Environment setup script that calls mt_coordinator.sh with automatic micromamba setup
# Usage: bash mt_setup.sh <srr_list.txt> <mt_ref.fasta> <outdir> [--threads N] [--jobs P] [--resume] [--dry-run]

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

# Function to setup disk formatting and mounting
setup_data_disk() {
    local device="/dev/nvme1n1"
    local mount_point="/mnt/data"
    
    log_info "Checking if data disk setup is needed..."
    
    # Check if already mounted
    if mountpoint -q "$mount_point"; then
        log_success "$mount_point is already mounted, skipping disk setup"
        return 0
    fi
    
    # Check if device exists
    if [[ ! -b "$device" ]]; then
        log_warn "Device $device not found, skipping disk setup (might not be an AWS instance with additional storage)"
        return 0
    fi
    
    log_info "Setting up data disk $device..."
    
    # Check if device is already formatted with XFS
    if ! blkid "$device" | grep -q "TYPE=\"xfs\""; then
        log_info "Formatting $device with XFS filesystem..."
        if ! sudo mkfs.xfs -f "$device"; then
            log_error "Failed to format $device with XFS"
            exit 1
        fi
        log_success "Successfully formatted $device with XFS"
    else
        log_info "Device $device already has XFS filesystem"
    fi
    
    # Create mount point if it doesn't exist
    if [[ ! -d "$mount_point" ]]; then
        log_info "Creating mount point $mount_point..."
        sudo mkdir -p "$mount_point"
    fi
    
    # Mount the device
    log_info "Mounting $device to $mount_point..."
    if ! sudo mount "$device" "$mount_point"; then
        log_error "Failed to mount $device to $mount_point"
        exit 1
    fi
    
    # Change ownership to current user
    log_info "Setting ownership of $mount_point to $USER..."
    sudo chown "$USER:$USER" "$mount_point"
    sudo chmod 755 "$mount_point"
    
    # Add to /etc/fstab for persistent mounting
    local uuid=$(blkid -s UUID -o value "$device")
    local fstab_entry="UUID=$uuid $mount_point xfs defaults,nofail 0 2"
    
    if ! grep -q "$mount_point" /etc/fstab; then
        log_info "Adding entry to /etc/fstab for persistent mounting..."
        echo "$fstab_entry" | sudo tee -a /etc/fstab
        log_success "Added fstab entry: $fstab_entry"
    else
        log_info "Mount point already exists in /etc/fstab"
    fi
    
    # Verify the setup
    log_info "Verifying disk setup..."
    if mountpoint -q "$mount_point" && [[ -w "$mount_point" ]]; then
        local available_space=$(df -h "$mount_point" | tail -1 | awk '{print $4}')
        log_success "Data disk setup complete! Available space: $available_space"
        log_info "Mount point: $mount_point (owned by $USER)"
    else
        log_error "Disk setup verification failed"
        exit 1
    fi
}

# Function to install essential system packages
install_system_packages() {
    log_info "Installing essential system packages..."
    
    # Check if we need to install packages
    local missing_packages=()
    
    for pkg in bzip2 curl ca-certificates tar; do
        if ! dpkg -l | grep -q "^ii  $pkg "; then
            missing_packages+=("$pkg")
        fi
    done
    
    if [[ ${#missing_packages[@]} -eq 0 ]]; then
        log_success "All required system packages are already installed"
        return 0
    fi
    
    log_info "Missing packages: ${missing_packages[*]}"
    log_info "Updating package lists..."
    
    if ! sudo apt-get update; then
        log_error "Failed to update package lists"
        exit 1
    fi
    
    log_info "Installing packages: bzip2 curl ca-certificates tar"
    if ! sudo apt-get install -y bzip2 curl ca-certificates tar; then
        log_error "Failed to install required system packages"
        exit 1
    fi
    
    log_success "System packages installed successfully"
}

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

# Setup data disk first (for AWS instances)
setup_data_disk

# Install essential system packages
install_system_packages

# Check system requirements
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

# Enhanced tool verification with version checking
log_info "Verifying required tools with version information..."
declare -A TOOL_VERSIONS
declare -A TOOL_PATHS

for tool in fastq-dump fasterq-dump sam-dump prefetch minimap2 samtools bcftools; do
    if command -v "$tool" >/dev/null 2>&1; then
        TOOL_PATHS["$tool"]=$(which "$tool")
        
        # Get version information
        case "$tool" in
            fasterq-dump|fastq-dump|sam-dump|prefetch)
                TOOL_VERSIONS["$tool"]=$("$tool" --version 2>&1 | head -1 | grep -o '[0-9]\+\.[0-9]\+\.[0-9]\+' || echo "unknown")
                ;;
            minimap2)
                TOOL_VERSIONS["$tool"]=$("$tool" --version 2>&1 | head -1 || echo "unknown")
                ;;
            samtools|bcftools)
                TOOL_VERSIONS["$tool"]=$("$tool" --version 2>&1 | head -1 | grep -o '[0-9]\+\.[0-9]\+\.*[0-9]*' || echo "unknown")
                ;;
        esac
        
        log_success "$tool: ${TOOL_PATHS[$tool]} (v${TOOL_VERSIONS[$tool]})"
    else
        log_error "$tool not found in mito_pipeline environment"
        log_error "This indicates an incomplete environment setup"
        exit 1
    fi
done

# Check for potential version conflicts or issues
log_info "Checking for potential tool compatibility issues..."
if [[ "${TOOL_VERSIONS[samtools]}" < "1.10" ]]; then
    log_warn "samtools version ${TOOL_VERSIONS[samtools]} is quite old - consider updating"
fi

if [[ "${TOOL_VERSIONS[minimap2]}" < "2.20" ]]; then
    log_warn "minimap2 version ${TOOL_VERSIONS[minimap2]} may have performance issues with large files"
fi

# Show tool versions
log_info "Tool versions:"
echo "  SRA Toolkit: $(fasterq-dump --version 2>&1 | head -1)"
echo "  minimap2: $(minimap2 --version 2>&1 | head -1)"
echo "  samtools: $(samtools --version | head -1)"
echo "  bcftools: $(bcftools --version | head -1)"
echo

# Enhanced batch script execution with monitoring
log_info "Starting mt_coordinator.sh with environment activated..."
log_info "Command: bash $SCRIPT_DIR/mt_coordinator.sh $*"

# Set up environment variables for enhanced debugging
export DEBUG="${DEBUG:-0}"
if [[ "$*" =~ --debug ]]; then
    export DEBUG=1
    log_info "Debug mode enabled via command line"
fi

# Create a monitoring script for the batch process
BATCH_MONITOR_LOG="mt_batch_monitor_$(date +%Y%m%d_%H%M%S).log"
log_info "Batch monitoring log: $BATCH_MONITOR_LOG"

# Start resource monitoring in background
if [[ "$DEBUG" == "1" ]]; then
    {
        while true; do
            echo "[$(date +'%F %T')] MONITOR: $(free -h | grep Mem:)" >> "$BATCH_MONITOR_LOG"
            echo "[$(date +'%F %T')] MONITOR: Load: $(uptime | grep -o 'load average:.*')" >> "$BATCH_MONITOR_LOG"
            if [[ -d "/mnt/data" ]]; then
                echo "[$(date +'%F %T')] MONITOR: NVMe: $(df -h /mnt/data | tail -1)" >> "$BATCH_MONITOR_LOG"
            fi
            sleep 300  # Every 5 minutes
        done
    } &
    MONITOR_PID=$!
    log_info "Started resource monitoring (PID: $MONITOR_PID)"
fi

# Execute the batch script with enhanced error handling
if bash "$SCRIPT_DIR/mt_coordinator.sh" "$@"; then
    BATCH_EXIT_CODE=0
    log_success "mt_coordinator.sh completed successfully"
else
    BATCH_EXIT_CODE=$?
    log_error "mt_coordinator.sh failed with exit code: $BATCH_EXIT_CODE"
    
    # Capture final system state for debugging
    log_error "Final system state:"
    log_error "  Memory: $(free -h | grep Mem: || echo 'unknown')"
    log_error "  Disk: $(df -h /mnt/data 2>/dev/null | tail -1 || echo 'unknown')"
    log_error "  Processes: $(pgrep -f 'fasterq-dump\|minimap2\|samtools' | wc -l || echo '0') active"
fi

# Stop monitoring
if [[ -n "${MONITOR_PID:-}" ]]; then
    kill "$MONITOR_PID" 2>/dev/null || true
    wait "$MONITOR_PID" 2>/dev/null || true
    log_info "Stopped resource monitoring"
fi

exit $BATCH_EXIT_CODE
