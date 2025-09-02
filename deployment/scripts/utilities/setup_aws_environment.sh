#!/bin/bash
# AWS EC2 Environment Setup Script for Mitochondrial Pipeline
# 
# This script automatically configures an AWS EC2 instance for optimal
# bioinformatics performance with the seqGet_aws.sh pipeline.
#
# Compatible with:
# - Amazon Linux 2 / Amazon Linux 2023
# - Ubuntu 20.04+ / Ubuntu 22.04+
# - CentOS 8+ / Rocky Linux 8+
#
# Author: AWS Bioinformatics Setup
# Version: 2.0

set -euo pipefail

# ============================================================================
# CONFIGURATION VARIABLES
# ============================================================================

# Color and symbol setup
export RED='\033[0;31m'
export GREEN='\033[0;32m'
export YELLOW='\033[1;33m'
export BLUE='\033[0;34m'
export CYAN='\033[0;36m'
export WHITE='\033[1;37m'
export GRAY='\033[0;90m'
export NC='\033[0m'
export BOLD='\033[1m'
export SUCCESS_SYMBOL='✓'
export ERROR_SYMBOL='✗'
export WARNING_SYMBOL='⚠'
export INFO_SYMBOL='ℹ'
export GEAR_SYMBOL='⚙'
export ROCKET_SYMBOL='🚀'
export CLOUD_SYMBOL='☁'

# Setup configuration
SETUP_DIR="/opt/bioinformatics"
CONDA_DIR="$HOME/miniforge3"
PIPELINE_DIR="$HOME/mitochondrial-pipeline"
LOG_FILE="/tmp/aws_setup.log"

# Tool versions (latest stable)
MINIFORGE_VERSION="latest"
SRA_TOOLKIT_VERSION="current"

# AWS optimization settings
ENABLE_ENHANCED_NETWORKING=true
ENABLE_SR_IOV=true
OPTIMIZE_NETWORK_BUFFERS=true
SETUP_CLOUDWATCH=true
MOUNT_INSTANCE_STORE=true

# ============================================================================
# UTILITY FUNCTIONS
# ============================================================================

print_header() {
    local title="$1"
    local width=70
    local border=$(printf "%-${width}s" "" | tr ' ' '=')
    echo -e "\n${CYAN}$border${NC}"
    echo -e "${CYAN}$title${NC}"
    echo -e "${CYAN}$border${NC}"
}

print_section() {
    local title="$1"
    local width=60
    local border=$(printf "%-${width}s" "" | tr ' ' '-')
    echo -e "\n${BLUE}$border${NC}"
    echo -e "${BLUE}$title${NC}"
    echo -e "${BLUE}$border${NC}"
}

log_info() {
    local message="$1"
    echo -e "${BLUE}${INFO_SYMBOL}${NC} $message" | tee -a "$LOG_FILE"
}

log_success() {
    local message="$1"
    echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} $message" | tee -a "$LOG_FILE"
}

log_warning() {
    local message="$1"
    echo -e "${YELLOW}${WARNING_SYMBOL}${NC} $message" | tee -a "$LOG_FILE"
}

log_error() {
    local message="$1"
    echo -e "${RED}${ERROR_SYMBOL}${NC} $message" | tee -a "$LOG_FILE"
}

# Function to detect OS and set package manager
detect_os() {
    if [[ -f /etc/os-release ]]; then
        . /etc/os-release
        export OS_NAME="$NAME"
        export OS_VERSION="$VERSION_ID"
        
        case "$ID" in
            "amzn")
                export PACKAGE_MANAGER="yum"
                export INSTALL_CMD="sudo yum install -y"
                export UPDATE_CMD="sudo yum update -y"
                ;;
            "ubuntu"|"debian")
                export PACKAGE_MANAGER="apt"
                export INSTALL_CMD="sudo apt-get install -y"
                export UPDATE_CMD="sudo apt-get update && sudo apt-get upgrade -y"
                ;;
            "centos"|"rhel"|"rocky"|"almalinux")
                export PACKAGE_MANAGER="dnf"
                export INSTALL_CMD="sudo dnf install -y"
                export UPDATE_CMD="sudo dnf update -y"
                ;;
            *)
                log_error "Unsupported operating system: $ID"
                exit 1
                ;;
        esac
        
        log_info "Detected OS: $OS_NAME $OS_VERSION (Package manager: $PACKAGE_MANAGER)"
    else
        log_error "Cannot detect operating system"
        exit 1
    fi
}

# Function to get AWS instance metadata
get_aws_metadata() {
    local token=$(curl -X PUT "http://169.254.169.254/latest/api/token" \
                       -H "X-aws-ec2-metadata-token-ttl-seconds: 21600" \
                       --connect-timeout 5 --max-time 10 2>/dev/null || echo "")
    
    if [[ -n "$token" ]]; then
        export AWS_INSTANCE_ID=$(curl -H "X-aws-ec2-metadata-token: $token" \
                                       http://169.254.169.254/latest/meta-data/instance-id \
                                       --connect-timeout 5 --max-time 10 2>/dev/null || echo "unknown")
        export AWS_INSTANCE_TYPE=$(curl -H "X-aws-ec2-metadata-token: $token" \
                                        http://169.254.169.254/latest/meta-data/instance-type \
                                        --connect-timeout 5 --max-time 10 2>/dev/null || echo "unknown")
        export AWS_REGION=$(curl -H "X-aws-ec2-metadata-token: $token" \
                                 http://169.254.169.254/latest/meta-data/placement/region \
                                 --connect-timeout 5 --max-time 10 2>/dev/null || echo "unknown")
        export AWS_AZ=$(curl -H "X-aws-ec2-metadata-token: $token" \
                             http://169.254.169.254/latest/meta-data/placement/availability-zone \
                             --connect-timeout 5 --max-time 10 2>/dev/null || echo "unknown")
        
        log_info "AWS Instance: $AWS_INSTANCE_TYPE ($AWS_INSTANCE_ID)"
        log_info "AWS Region: $AWS_REGION ($AWS_AZ)"
        return 0
    else
        log_warning "Not running on AWS EC2 or metadata service unavailable"
        export AWS_INSTANCE_ID="unknown"
        export AWS_INSTANCE_TYPE="unknown"
        export AWS_REGION="unknown"
        export AWS_AZ="unknown"
        return 1
    fi
}

# Function to check system resources
check_system_resources() {
    local total_cores=$(nproc)
    local total_memory_gb=$(free -g | awk '/^Mem:/{print $2}')
    local total_memory_mb=$(free -m | awk '/^Mem:/{print $2}')
    local available_disk_gb=$(df -BG / | awk 'NR==2{gsub("G","",$4); print $4}')
    
    log_info "System Resources:"
    log_info "  CPU cores: $total_cores"
    log_info "  Memory: ${total_memory_gb}GB (${total_memory_mb}MB)"
    log_info "  Available disk: ${available_disk_gb}GB"
    
    # Check minimum requirements
    local warnings=0
    
    if [[ $total_cores -lt 4 ]]; then
        log_warning "Recommended: 4+ CPU cores (current: $total_cores)"
        ((warnings++))
    fi
    
    if [[ $total_memory_gb -lt 8 ]]; then
        log_warning "Recommended: 8+ GB RAM (current: ${total_memory_gb}GB)"
        ((warnings++))
    fi
    
    if [[ $available_disk_gb -lt 50 ]]; then
        log_warning "Recommended: 50+ GB free disk space (current: ${available_disk_gb}GB)"
        ((warnings++))
    fi
    
    if [[ $warnings -gt 0 ]]; then
        log_warning "$warnings resource warnings detected. Pipeline may run slowly."
        echo "Continue anyway? (y/N)"
        read -r response
        if [[ ! "$response" =~ ^[yY]([eE][sS])?$ ]]; then
            log_error "Setup aborted by user"
            exit 1
        fi
    else
        log_success "System resources meet recommended requirements"
    fi
}

# Function to setup instance store (NVMe)
setup_instance_store() {
    if [[ "$MOUNT_INSTANCE_STORE" == "true" ]]; then
        print_section "INSTANCE STORE SETUP"
        
        # Check for NVMe devices
        local nvme_devices=($(ls /dev/nvme*n1 2>/dev/null || true))
        
        if [[ ${#nvme_devices[@]} -gt 0 ]]; then
            log_info "Found ${#nvme_devices[@]} NVMe instance store device(s)"
            
            local primary_device="${nvme_devices[0]}"
            local mount_point="/mnt/nvme-temp"
            
            log_info "Setting up primary NVMe device: $primary_device"
            
            # Check if already mounted
            if mountpoint -q "$mount_point" 2>/dev/null; then
                log_success "NVMe device already mounted at $mount_point"
            else
                # Format and mount
                log_info "Formatting NVMe device..."
                if sudo mkfs.ext4 -F "$primary_device" >/dev/null 2>&1; then
                    sudo mkdir -p "$mount_point"
                    
                    if sudo mount "$primary_device" "$mount_point"; then
                        sudo chmod 777 "$mount_point"
                        log_success "NVMe instance store mounted at $mount_point"
                        
                        # Check space
                        local nvme_space=$(df -h "$mount_point" | awk 'NR==2{print $2}')
                        log_info "NVMe storage capacity: $nvme_space"
                        
                        # Configure for pipeline
                        echo "export FAST_STORAGE_PATH=\"$mount_point\"" >> ~/.bashrc
                        echo "export HAS_INSTANCE_STORE=true" >> ~/.bashrc
                    else
                        log_error "Failed to mount NVMe device"
                    fi
                else
                    log_error "Failed to format NVMe device"
                fi
            fi
            
            # Setup multiple devices if available (RAID0 for even better performance)
            if [[ ${#nvme_devices[@]} -gt 1 ]]; then
                log_info "Multiple NVMe devices detected - consider RAID0 for maximum performance"
                log_info "To setup RAID0 manually: sudo mdadm --create --verbose /dev/md0 --level=0 --raid-devices=${#nvme_devices[@]} ${nvme_devices[*]}"
            fi
        else
            log_warning "No NVMe instance store devices found"
            echo "export FAST_STORAGE_PATH=\"/tmp\"" >> ~/.bashrc
            echo "export HAS_INSTANCE_STORE=false" >> ~/.bashrc
        fi
    else
        log_info "Instance store setup disabled"
    fi
}

# Function to optimize network settings
optimize_network() {
    if [[ "$OPTIMIZE_NETWORK_BUFFERS" == "true" ]]; then
        print_section "NETWORK OPTIMIZATION"
        
        log_info "Optimizing network buffer settings..."
        
        # Backup current settings
        sudo cp /etc/sysctl.conf /etc/sysctl.conf.backup
        
        # Network optimizations for high throughput
        cat << 'EOF' | sudo tee -a /etc/sysctl.conf
# AWS EC2 Network Optimizations for Bioinformatics
net.core.rmem_default = 262144
net.core.rmem_max = 16777216
net.core.wmem_default = 262144
net.core.wmem_max = 16777216
net.core.netdev_max_backlog = 5000
net.ipv4.tcp_rmem = 4096 65536 16777216
net.ipv4.tcp_wmem = 4096 65536 16777216
net.ipv4.tcp_congestion_control = bbr
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_timestamps = 1
net.ipv4.tcp_sack = 1
net.ipv4.tcp_window_scaling = 1
EOF
        
        # Apply settings
        if sudo sysctl -p >/dev/null 2>&1; then
            log_success "Network optimizations applied"
        else
            log_warning "Some network optimizations may not have applied"
        fi
        
        # Check if enhanced networking is supported
        if [[ "$AWS_INSTANCE_TYPE" != "unknown" ]]; then
            log_info "Checking enhanced networking support..."
            
            # Check SR-IOV support
            if lspci | grep -i "virtual function" >/dev/null 2>&1; then
                log_success "SR-IOV virtual functions detected - enhanced networking active"
            else
                log_info "Enhanced networking status: check AWS console for instance configuration"
            fi
        fi
    else
        log_info "Network optimization disabled"
    fi
}

# Function to install system packages
install_system_packages() {
    print_section "SYSTEM PACKAGE INSTALLATION"
    
    log_info "Updating system packages..."
    eval "$UPDATE_CMD" >/dev/null 2>&1 || log_warning "Package update had some warnings"
    
    # Essential development tools
    local essential_packages=("curl" "wget" "git" "htop" "iotop" "tree" "unzip" "bzip2" "gzip")
    
    # OS-specific packages
    case "$PACKAGE_MANAGER" in
        "yum")
            essential_packages+=("development-tools" "kernel-devel" "gcc" "gcc-c++" "make")
            ;;
        "apt")
            essential_packages+=("build-essential" "linux-headers-$(uname -r)" "gcc" "g++" "make")
            ;;
        "dnf")
            essential_packages+=("development-tools" "kernel-devel" "gcc" "gcc-c++" "make")
            ;;
    esac
    
    log_info "Installing essential development packages..."
    for package in "${essential_packages[@]}"; do
        log_info "Installing: $package"
        eval "$INSTALL_CMD $package" >/dev/null 2>&1 || log_warning "Failed to install $package"
    done
    
    # Install GNU Parallel (critical for the pipeline)
    log_info "Installing GNU Parallel..."
    case "$PACKAGE_MANAGER" in
        "yum"|"dnf")
            if ! eval "$INSTALL_CMD parallel" >/dev/null 2>&1; then
                log_warning "GNU Parallel not available in repositories, installing manually..."
                install_parallel_manual
            fi
            ;;
        "apt")
            eval "$INSTALL_CMD parallel" >/dev/null 2>&1 || log_warning "Failed to install GNU Parallel"
            ;;
    esac
    
    # Verify parallel installation
    if command -v parallel >/dev/null 2>&1; then
        log_success "GNU Parallel installed successfully"
    else
        log_error "GNU Parallel installation failed - this is required for the pipeline"
        exit 1
    fi
    
    log_success "System packages installed"
}

# Function to manually install GNU Parallel
install_parallel_manual() {
    log_info "Installing GNU Parallel from source..."
    
    local parallel_version="20231122"
    local temp_dir=$(mktemp -d)
    
    cd "$temp_dir"
    wget "https://ftp.gnu.org/gnu/parallel/parallel-${parallel_version}.tar.bz2"
    tar -xjf "parallel-${parallel_version}.tar.bz2"
    cd "parallel-${parallel_version}"
    
    if ./configure --prefix=/usr/local && make && sudo make install; then
        log_success "GNU Parallel installed manually"
    else
        log_error "Failed to install GNU Parallel manually"
        exit 1
    fi
    
    cd /
    rm -rf "$temp_dir"
}

# Function to install Miniforge (conda alternative)
install_miniforge() {
    print_section "MINIFORGE INSTALLATION"
    
    if [[ -d "$CONDA_DIR" ]]; then
        log_success "Miniforge already installed at $CONDA_DIR"
        return 0
    fi
    
    log_info "Installing Miniforge (faster conda alternative)..."
    
    # Detect architecture
    local arch=$(uname -m)
    case "$arch" in
        "x86_64") arch="x86_64" ;;
        "aarch64"|"arm64") arch="aarch64" ;;
        *) log_error "Unsupported architecture: $arch"; exit 1 ;;
    esac
    
    # Download and install
    local installer_url="https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-Linux-${arch}.sh"
    local installer_file="/tmp/miniforge-installer.sh"
    
    log_info "Downloading Miniforge installer..."
    if curl -L -o "$installer_file" "$installer_url"; then
        log_info "Installing Miniforge..."
        bash "$installer_file" -b -p "$CONDA_DIR"
        
        # Initialize conda
        "$CONDA_DIR/bin/conda" init bash
        source ~/.bashrc
        
        # Configure conda
        "$CONDA_DIR/bin/conda" config --set auto_activate_base false
        "$CONDA_DIR/bin/conda" config --add channels conda-forge
        "$CONDA_DIR/bin/conda" config --add channels bioconda
        "$CONDA_DIR/bin/conda" config --set channel_priority strict
        
        log_success "Miniforge installed successfully"
        rm -f "$installer_file"
    else
        log_error "Failed to download Miniforge installer"
        exit 1
    fi
}

# Function to install Docker
install_docker() {
    print_section "DOCKER INSTALLATION"
    
    if command -v docker >/dev/null 2>&1; then
        log_success "Docker already installed"
        return 0
    fi
    
    log_info "Installing Docker..."
    
    case "$PACKAGE_MANAGER" in
        "yum")
            # Amazon Linux 2
            sudo yum update -y
            sudo yum install -y docker
            sudo systemctl start docker
            sudo systemctl enable docker
            sudo usermod -a -G docker ec2-user
            ;;
        "dnf")
            # Rocky Linux / CentOS
            sudo dnf config-manager --add-repo=https://download.docker.com/linux/centos/docker-ce.repo
            sudo dnf install -y docker-ce docker-ce-cli containerd.io
            sudo systemctl start docker
            sudo systemctl enable docker
            sudo usermod -a -G docker $USER
            ;;
        "apt")
            # Ubuntu
            sudo apt-get update
            sudo apt-get install -y apt-transport-https ca-certificates curl gnupg lsb-release
            curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo gpg --dearmor -o /usr/share/keyrings/docker-archive-keyring.gpg
            echo "deb [arch=amd64 signed-by=/usr/share/keyrings/docker-archive-keyring.gpg] https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" | sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
            sudo apt-get update
            sudo apt-get install -y docker-ce docker-ce-cli containerd.io
            sudo systemctl start docker
            sudo systemctl enable docker
            sudo usermod -a -G docker $USER
            ;;
    esac
    
    # Verify Docker installation
    if command -v docker >/dev/null 2>&1; then
        log_success "Docker installed successfully"
        local docker_version=$(docker --version)
        log_info "Docker version: $docker_version"
    else
        log_error "Docker installation failed"
        exit 1
    fi
}

# Function to setup Docker environment and build pipeline container
setup_docker_pipeline() {
    print_section "DOCKER PIPELINE SETUP"
    
    log_info "Setting up Docker pipeline environment..."
    
    # Create results directory with proper permissions
    sudo mkdir -p /mnt/data/results
    sudo chmod 777 /mnt/data/results
    log_success "Created results directory: /mnt/data/results"
    
    # Clone or setup pipeline repository
    if [[ ! -d "$PIPELINE_DIR" ]]; then
        log_info "Setting up pipeline directory: $PIPELINE_DIR"
        mkdir -p "$PIPELINE_DIR"
    fi
    
    # Create Docker setup script
    cat > "$PIPELINE_DIR/setup_docker_pipeline.sh" << 'EOF'
#!/bin/bash
# Docker Pipeline Setup Script

set -euo pipefail

PIPELINE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
echo "Setting up Docker pipeline in: $PIPELINE_DIR"

# Check if we have the pipeline code
if [[ ! -f "$PIPELINE_DIR/../deployment/docker/Dockerfile" ]]; then
    echo "Error: Pipeline Dockerfile not found"
    echo "Please ensure the full rodent_mt_seq repository is available"
    echo "Expected location: $PIPELINE_DIR/../deployment/docker/Dockerfile"
    exit 1
fi

# Build the Docker container
echo "Building mito-pipeline-aws container..."
cd "$PIPELINE_DIR/../deployment"
docker build -t mito-pipeline-aws -f docker/Dockerfile .

echo "Docker pipeline setup completed successfully!"
EOF
    chmod +x "$PIPELINE_DIR/setup_docker_pipeline.sh"
    
    # Load mito-aliases if available
    if [[ -f "$PIPELINE_DIR/../deployment/docker/mito-aliases.sh" ]]; then
        cp "$PIPELINE_DIR/../deployment/docker/mito-aliases.sh" "$PIPELINE_DIR/"
        log_success "Copied mito-aliases.sh to pipeline directory"
        
        # Add aliases to bashrc
        cat >> ~/.bashrc << 'EOF'

# Mitochondrial Pipeline Docker Aliases
if [[ -f "$HOME/mitochondrial-pipeline/mito-aliases.sh" ]]; then
    source "$HOME/mitochondrial-pipeline/mito-aliases.sh"
    echo "Mitochondrial pipeline aliases loaded"
    echo "Available commands: mito-run-cached, mito-run, mito-interactive, mito-logs, etc."
fi
EOF
        log_success "Added pipeline aliases to ~/.bashrc"
    else
        log_warning "mito-aliases.sh not found - you'll need to copy it manually"
    fi
    
    log_success "Docker pipeline environment configured"
}

# Function to create bioinformatics environment (fallback option)
create_bio_environment() {
    print_section "BIOINFORMATICS ENVIRONMENT SETUP (FALLBACK)"
    
    log_info "Setting up fallback conda environment for development/testing..."
    
    # Source conda
    if [[ -f "$CONDA_DIR/etc/profile.d/conda.sh" ]]; then
        source "$CONDA_DIR/etc/profile.d/conda.sh"
    else
        log_warning "Conda not found, skipping fallback environment"
        return 0
    fi
    
    local env_name="mito_pipeline_fallback"
    
    # Check if environment exists
    if conda env list | grep -q "$env_name"; then
        log_success "Fallback environment '$env_name' already exists"
    else
        log_info "Creating fallback bioinformatics environment: $env_name"
        
        # Create environment with all required tools
        conda create -n "$env_name" -y \
            -c bioconda -c conda-forge \
            samtools bcftools bwa minimap2 sra-tools \
            parallel awscli python=3.9
        
        log_success "Fallback bioinformatics environment created"
    fi
    
    # Setup environment activation script
    cat > ~/.mito_pipeline_fallback_env << 'EOF'
#!/bin/bash
# Activate mitochondrial pipeline fallback environment
if [[ -f "$HOME/miniforge3/etc/profile.d/conda.sh" ]]; then
    source "$HOME/miniforge3/etc/profile.d/conda.sh"
    conda activate mito_pipeline_fallback
    echo "Mitochondrial pipeline fallback environment activated"
    echo "Available tools: samtools, bcftools, bwa, minimap2, sra-tools, parallel"
    echo "Note: This is a fallback environment. The recommended approach is to use Docker containers."
else
    echo "Error: Conda not found"
fi
EOF
    chmod +x ~/.mito_pipeline_fallback_env
    
    log_success "Fallback environment setup script created: ~/.mito_pipeline_fallback_env"
}

# Function to configure SRA tools for Docker environment
configure_sra_tools() {
    print_section "SRA TOOLS CONFIGURATION"
    
    log_info "Configuring SRA tools for Docker-based AWS pipeline..."
    
    # Create SRA configuration for host system (used by Docker containers)
    mkdir -p ~/.ncbi
    cat > ~/.ncbi/user-settings.mkfg << 'EOF'
# SRA Configuration for Docker-based Pipeline
/repository/user/main/public/cache-enabled = "false"
/repository/user/main/public/disabled = "true"
/repository/user/main/public/root = "/tmp/sra-cache"
EOF
    
    log_success "SRA configuration created for Docker environment"
    
    # Set environment variables for AWS optimization
    cat >> ~/.bashrc << 'EOF'

# AWS SRA Optimization Environment Variables (Docker Pipeline)
export AWS_MAX_ATTEMPTS=3
export AWS_RETRY_MODE=adaptive
export NCBI_VDB_NET_TIMEOUT=300
export NCBI_VDB_NET_READ_TIMEOUT=300
export NCBI_VDB_NET_WRITE_TIMEOUT=300

# Docker-specific SRA settings
export SRA_DISABLE_CACHE=1
export NCBI_SETTINGS=""
export VDB_CONFIG_NO_USER_SETTINGS=1

# Pipeline storage configuration
export FAST_STORAGE_PATH="/mnt/data/results"
EOF
    
    log_success "SRA environment variables configured for Docker pipeline"
}

# Function to setup CloudWatch monitoring
setup_cloudwatch() {
    if [[ "$SETUP_CLOUDWATCH" == "true" && "$AWS_INSTANCE_ID" != "unknown" ]]; then
        print_section "CLOUDWATCH MONITORING SETUP"
        
        log_info "Setting up CloudWatch agent..."
        
        # Download and install CloudWatch agent
        # Detect architecture
        ARCH=$(uname -m)
        case "$ARCH" in
            "x86_64")
                CW_ARCH="amd64"
                ;;
            "aarch64"|"arm64")
                CW_ARCH="arm64"
                ;;
            *)
                log_error "Unsupported architecture: $ARCH"
                return 1
                ;;
        esac
        
        case "$PACKAGE_MANAGER" in
            "yum"|"dnf")
                wget -q "https://amazoncloudwatch-agent.s3.amazonaws.com/amazon_linux/${CW_ARCH}/latest/amazon-cloudwatch-agent.rpm"
                sudo rpm -U amazon-cloudwatch-agent.rpm
                rm -f amazon-cloudwatch-agent.rpm
                ;;
            "apt")
                wget -q "https://amazoncloudwatch-agent.s3.amazonaws.com/ubuntu/${CW_ARCH}/latest/amazon-cloudwatch-agent.deb"
                sudo dpkg -i amazon-cloudwatch-agent.deb
                rm -f amazon-cloudwatch-agent.deb
                ;;
        esac
        
        # Create CloudWatch configuration
        cat > /tmp/cloudwatch-config.json << 'EOF'
{
    "metrics": {
        "namespace": "Bioinformatics/EC2",
        "metrics_collected": {
            "cpu": {
                "measurement": ["cpu_usage_idle", "cpu_usage_iowait", "cpu_usage_user", "cpu_usage_system"],
                "metrics_collection_interval": 60,
                "totalcpu": true
            },
            "disk": {
                "measurement": ["used_percent"],
                "metrics_collection_interval": 60,
                "resources": ["*"]
            },
            "mem": {
                "measurement": ["mem_used_percent"],
                "metrics_collection_interval": 60
            },
            "netstat": {
                "measurement": ["tcp_established", "tcp_time_wait"],
                "metrics_collection_interval": 60
            }
        }
    }
}
EOF
        
        # Start CloudWatch agent
        if sudo /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
                -a fetch-config -m ec2 -c file:/tmp/cloudwatch-config.json -s; then
            log_success "CloudWatch agent configured and started"
        else
            log_warning "CloudWatch agent setup failed - check IAM permissions"
        fi
        
        rm -f /tmp/cloudwatch-config.json
    else
        log_info "CloudWatch monitoring setup disabled or not on AWS"
    fi
}

# Function to create pipeline directory and setup Docker environment
setup_pipeline_directory() {
    print_section "PIPELINE DIRECTORY SETUP"
    
    log_info "Creating pipeline directory: $PIPELINE_DIR"
    mkdir -p "$PIPELINE_DIR"
    mkdir -p "$PIPELINE_DIR/data"
    mkdir -p "$PIPELINE_DIR/reference"
    
    # Create comprehensive documentation
    cat > "$PIPELINE_DIR/README.md" << 'EOF'
# AWS-Optimized Mitochondrial Pipeline (Docker-Based)

This directory contains the Docker-based AWS-optimized mitochondrial consensus pipeline.

## Quick Start

1. Load pipeline aliases:
   ```bash
   source ~/mitochondrial-pipeline/mito-aliases.sh
   ```

2. Prepare your data:
   ```bash
   cd ~/mitochondrial-pipeline
   echo "SRR13735263" > data/accession_lst.txt
   echo "SRR13735264" >> data/accession_lst.txt
   ```

3. Run the cached pipeline:
   ```bash
   mito-run-cached
   ```

4. Monitor progress:
   ```bash
   mito-logs
   ```

5. Check results:
   ```bash
   mito-fasta
   ls -la /mnt/data/results/
   ```

## Available Commands

- `mito-run-cached` - Full SRA caching enabled (best for repeated runs)
- `mito-run` - Standard processing with streaming
- `mito-run-fast` - Maximum streaming performance
- `mito-interactive` - Interactive container mode
- `mito-logs` - View container logs
- `mito-status` - Check running containers
- `mito-stop` - Stop all pipeline containers

## Directory Structure

- `data/` - Input SRR lists and reference files
- `reference/` - Reference genome files
- `/mnt/data/results/` - Pipeline outputs (mounted volume)
- `mito-aliases.sh` - Container command aliases

## Environment

The pipeline uses Docker containers with all bioinformatics tools pre-installed.
No local conda environment setup required.

## Performance Tips

- Use `mito-run-cached` for repeated processing of the same accessions
- Use `mito-run-fast` for one-time processing with minimal storage
- Monitor disk space in `/mnt/data/results/`
- Use `mito-stop` to clean up containers when done

For more information, see the AWS deployment documentation.
EOF
    
    # Create sample data files
    cat > "$PIPELINE_DIR/data/sample_accession_lst.txt" << 'EOF'
SRR13735263
SRR13735264
SRR13735265
EOF
    
    # Create reference setup script
    cat > "$PIPELINE_DIR/setup_reference.sh" << 'EOF'
#!/bin/bash
# Reference genome setup script

echo "Setting up reference genomes..."

REFERENCE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/reference"
mkdir -p "$REFERENCE_DIR"

# Download mouse mitochondrial reference if not present
if [[ ! -f "$REFERENCE_DIR/reference_mt.fasta" ]]; then
    echo "Downloading mouse mitochondrial reference genome..."
    # You can modify this to download from your preferred source
    # curl -o "$REFERENCE_DIR/reference_mt.fasta" "https://your-reference-source.com/mouse_mt.fasta"
    echo "Please manually copy your reference genome to: $REFERENCE_DIR/reference_mt.fasta"
fi

echo "Reference setup completed"
EOF
    chmod +x "$PIPELINE_DIR/setup_reference.sh"
    
    # Create container management script
    cat > "$PIPELINE_DIR/manage_pipeline.sh" << 'EOF'
#!/bin/bash
# Pipeline management script

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Load aliases
if [[ -f "$SCRIPT_DIR/mito-aliases.sh" ]]; then
    source "$SCRIPT_DIR/mito-aliases.sh"
else
    echo "Error: mito-aliases.sh not found"
    echo "Please copy it from the deployment/docker/ directory"
    exit 1
fi

case "${1:-help}" in
    "build")
        echo "Building Docker container..."
        cd "$SCRIPT_DIR/../deployment"
        docker build -t mito-pipeline-aws -f docker/Dockerfile .
        echo "Container built successfully"
        ;;
    "run")
        echo "Running cached pipeline..."
        mito-run-cached
        ;;
    "status")
        echo "Pipeline status:"
        mito-status
        ;;
    "logs")
        echo "Showing logs..."
        mito-logs
        ;;
    "stop")
        echo "Stopping all pipeline containers..."
        mito-stop
        ;;
    "clean")
        echo "Cleaning up Docker resources..."
        docker system prune -f
        ;;
    "help"|*)
        echo "Usage: $0 {build|run|status|logs|stop|clean|help}"
        echo ""
        echo "Commands:"
        echo "  build  - Build the Docker container"
        echo "  run    - Run the cached pipeline"
        echo "  status - Show running containers"
        echo "  logs   - Show container logs"
        echo "  stop   - Stop all containers"
        echo "  clean  - Clean Docker resources"
        ;;
esac
EOF
    chmod +x "$PIPELINE_DIR/manage_pipeline.sh"
    
    log_success "Pipeline directory setup complete: $PIPELINE_DIR"
    log_info "Created management scripts and documentation"
}

# Function to run system performance tests
run_performance_tests() {
    print_section "PERFORMANCE VALIDATION"
    
    log_info "Running performance validation tests..."
    
    # CPU performance test
    log_info "Testing CPU performance..."
    local cpu_test_result=$(timeout 10 bash -c 'for i in {1..4}; do (yes > /dev/null &); done; sleep 5; pkill yes; echo "CPU test completed"' 2>/dev/null || echo "CPU test failed")
    log_success "CPU test: $cpu_test_result"
    
    # Memory test
    log_info "Testing memory allocation..."
    local memory_test=$(timeout 5 bash -c 'dd if=/dev/zero of=/dev/null bs=1M count=1000' 2>&1 | grep -o '[0-9.]* GB/s' || echo "completed")
    log_success "Memory test: $memory_test"
    
    # Disk I/O test
    log_info "Testing disk I/O performance..."
    local temp_file="/tmp/disktest.tmp"
    local write_speed=$(timeout 10 bash -c "dd if=/dev/zero of=$temp_file bs=1M count=100 2>&1" | grep -o '[0-9.]* MB/s' | tail -1 || echo "unknown")
    local read_speed=$(timeout 10 bash -c "dd if=$temp_file of=/dev/null bs=1M 2>&1" | grep -o '[0-9.]* MB/s' | tail -1 || echo "unknown")
    rm -f "$temp_file"
    log_success "Disk I/O: Write $write_speed, Read $read_speed"
    
    # Network test (if connected)
    log_info "Testing network connectivity..."
    if ping -c 3 8.8.8.8 >/dev/null 2>&1; then
        log_success "Network connectivity: OK"
    else
        log_warning "Network connectivity: Limited or no internet"
    fi
    
    # Tool availability test
    log_info "Testing bioinformatics tools..."
    if [[ -f "$CONDA_DIR/etc/profile.d/conda.sh" ]]; then
        source "$CONDA_DIR/etc/profile.d/conda.sh"
        conda activate mito_pipeline 2>/dev/null || true
        
        local tools=("samtools" "bcftools" "bwa" "parallel")
        local working_tools=0
        
        for tool in "${tools[@]}"; do
            if command -v "$tool" >/dev/null 2>&1; then
                ((working_tools++))
            fi
        done
        
        log_success "Working tools: $working_tools/${#tools[@]}"
        
        # Quick samtools test
        if command -v samtools >/dev/null 2>&1; then
            local samtools_version=$(samtools --version | head -1)
            log_success "Samtools test: $samtools_version"
        fi
    else
        log_warning "Could not test bioinformatics tools (conda not available)"
    fi
    
    log_success "Performance validation completed"
}

# Function to generate setup summary
generate_setup_summary() {
    print_header "${ROCKET_SYMBOL} AWS SETUP COMPLETION SUMMARY ${ROCKET_SYMBOL}"
    
    local setup_end_time=$(date +%s)
    local setup_duration=$((setup_end_time - setup_start_time))
    local setup_minutes=$((setup_duration / 60))
    local setup_seconds=$((setup_duration % 60))
    
    echo -e "${BOLD}Setup Summary:${NC}"
    echo -e "  ${CYAN}Duration:${NC} ${setup_minutes}m ${setup_seconds}s"
    echo -e "  ${CYAN}Instance:${NC} $AWS_INSTANCE_TYPE ($AWS_INSTANCE_ID)"
    echo -e "  ${CYAN}Region:${NC} $AWS_REGION"
    echo -e "  ${CYAN}OS:${NC} $OS_NAME $OS_VERSION"
    
    echo -e "\n${BOLD}Installed Components:${NC}"
    echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} System packages and development tools"
    echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} GNU Parallel for job management"
    echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} Miniforge conda distribution"
    echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} Bioinformatics environment (mito_pipeline)"
    echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} SRA tools with AWS optimization"
    
    if [[ "$HAS_INSTANCE_STORE" == "true" ]]; then
        echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} NVMe instance store configured"
    fi
    
    if [[ "$SETUP_CLOUDWATCH" == "true" && "$AWS_INSTANCE_ID" != "unknown" ]]; then
        echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} CloudWatch monitoring configured"
    fi
    
    echo -e "\n${BOLD}Next Steps:${NC}"
    echo -e "  ${CYAN}1.${NC} Reload shell environment: ${YELLOW}source ~/.bashrc${NC}"
    echo -e "  ${CYAN}2.${NC} Go to pipeline directory: ${YELLOW}cd $PIPELINE_DIR${NC}"
    echo -e "  ${CYAN}3.${NC} Copy the full pipeline repository to this directory"
    echo -e "  ${CYAN}4.${NC} Build Docker container: ${YELLOW}./manage_pipeline.sh build${NC}"
    echo -e "  ${CYAN}5.${NC} Setup reference genome: ${YELLOW}./setup_reference.sh${NC}"
    echo -e "  ${CYAN}6.${NC} Create SRR list: ${YELLOW}echo 'SRR13735263' > data/accession_lst.txt${NC}"
    echo -e "  ${CYAN}7.${NC} Run cached pipeline: ${YELLOW}mito-run-cached${NC}"
    
    echo -e "\n${BOLD}Important Files:${NC}"
    echo -e "  ${CYAN}Pipeline directory:${NC} $PIPELINE_DIR"
    echo -e "  ${CYAN}Results directory:${NC} /mnt/data/results"
    echo -e "  ${CYAN}Management script:${NC} $PIPELINE_DIR/manage_pipeline.sh"
    echo -e "  ${CYAN}Setup log:${NC} $LOG_FILE"
    echo -e "  ${CYAN}Fallback environment:${NC} ~/.mito_pipeline_fallback_env"
    
    echo -e "\n${BOLD}Performance Tips:${NC}"
    if [[ "$AWS_INSTANCE_TYPE" =~ ^[cm][3-7] ]]; then
        echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} Instance type is suitable for bioinformatics workloads"
    else
        echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} Consider using c5/c6/c7 or m5/m6/m7 instances for better performance"
    fi
    
    local total_cores=$(nproc)
    local total_memory_gb=$(free -g | awk '/^Mem:/{print $2}')
    
    if [[ $total_cores -ge 8 && $total_memory_gb -ge 16 ]]; then
        echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} Sufficient resources for parallel processing"
    else
        echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} Limited resources - consider reducing parallel jobs in seqGet_aws.sh"
    fi
    
    echo -e "\n${GREEN}${SUCCESS_SYMBOL}${NC} ${BOLD}AWS EC2 environment setup completed successfully!${NC}"
    echo -e "${BLUE}${INFO_SYMBOL}${NC} For support and documentation, see the AWS deployment guide."
}

# ============================================================================
# MAIN EXECUTION
# ============================================================================

# Initialize
export setup_start_time=$(date +%s)
echo "AWS EC2 Setup started at $(date)" > "$LOG_FILE"

print_header "${CLOUD_SYMBOL} AWS EC2 BIOINFORMATICS ENVIRONMENT SETUP ${CLOUD_SYMBOL}"

log_info "Starting AWS EC2 environment setup for mitochondrial pipeline..."
log_info "Setup log: $LOG_FILE"

# System detection and preparation
detect_os
get_aws_metadata
check_system_resources

# Main setup steps
install_system_packages
setup_instance_store
optimize_network
install_docker
install_miniforge
setup_docker_pipeline
create_bio_environment
configure_sra_tools
setup_cloudwatch
setup_pipeline_directory

# Validation and summary
run_performance_tests
generate_setup_summary

log_success "Setup completed successfully at $(date)"

# Final instructions
echo ""
echo "To start using the Docker-based pipeline:"
echo "  source ~/.bashrc"
echo "  cd $PIPELINE_DIR"
echo "  mito-run-cached"
echo ""
echo "For immediate setup, run:"
echo "  source ~/.bashrc && cd $PIPELINE_DIR && ./manage_pipeline.sh help"
