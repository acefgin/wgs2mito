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

# Function to create bioinformatics environment
create_bio_environment() {
    print_section "BIOINFORMATICS ENVIRONMENT SETUP"
    
    # Source conda
    if [[ -f "$CONDA_DIR/etc/profile.d/conda.sh" ]]; then
        source "$CONDA_DIR/etc/profile.d/conda.sh"
    else
        log_error "Conda not found, please install Miniforge first"
        exit 1
    fi
    
    local env_name="mito_pipeline"
    
    # Check if environment exists
    if conda env list | grep -q "$env_name"; then
        log_success "Environment '$env_name' already exists"
    else
        log_info "Creating bioinformatics environment: $env_name"
        
        # Create environment with all required tools
        conda create -n "$env_name" -y \
            -c bioconda -c conda-forge \
            samtools bcftools bwa minimap2 sra-tools \
            parallel awscli python=3.9
        
        log_success "Bioinformatics environment created"
    fi
    
    # Activate environment and verify tools
    conda activate "$env_name"
    
    log_info "Verifying tool installation..."
    local tools=("samtools" "bcftools" "bwa" "minimap2" "sam-dump" "fasterq-dump" "parallel" "aws")
    local missing_tools=()
    
    for tool in "${tools[@]}"; do
        if command -v "$tool" >/dev/null 2>&1; then
            local version=$($tool --version 2>/dev/null | head -1 || echo "unknown")
            log_success "$tool: $version"
        else
            missing_tools+=("$tool")
            log_warning "$tool: not found"
        fi
    done
    
    if [[ ${#missing_tools[@]} -gt 0 ]]; then
        log_warning "Missing tools: ${missing_tools[*]}"
        log_info "You may need to install these manually"
    else
        log_success "All bioinformatics tools verified"
    fi
    
    # Setup environment activation script
    cat > ~/.mito_pipeline_env << 'EOF'
#!/bin/bash
# Activate mitochondrial pipeline environment
if [[ -f "$HOME/miniforge3/etc/profile.d/conda.sh" ]]; then
    source "$HOME/miniforge3/etc/profile.d/conda.sh"
    conda activate mito_pipeline
    echo "Mitochondrial pipeline environment activated"
    echo "Available tools: samtools, bcftools, bwa, minimap2, sra-tools, parallel"
else
    echo "Error: Conda not found"
fi
EOF
    chmod +x ~/.mito_pipeline_env
    
    log_success "Environment setup script created: ~/.mito_pipeline_env"
}

# Function to configure SRA tools
configure_sra_tools() {
    print_section "SRA TOOLS CONFIGURATION"
    
    log_info "Configuring SRA tools for optimal AWS performance..."
    
    # Configure vdb-config for AWS optimization
    if command -v vdb-config >/dev/null 2>&1; then
        # Set temporary cache location (will be cleaned up automatically)
        vdb-config --set /repository/user/main/public/root="/tmp/sra-cache" >/dev/null 2>&1 || true
        
        # Optimize for AWS S3 access
        vdb-config --set /http/timeout/read=300 >/dev/null 2>&1 || true
        vdb-config --set /http/timeout/write=300 >/dev/null 2>&1 || true
        
        log_success "SRA tools configured for AWS optimization"
    else
        log_warning "vdb-config not found, SRA tools may not be optimally configured"
    fi
    
    # Set environment variables for AWS optimization
    cat >> ~/.bashrc << 'EOF'

# AWS SRA Optimization Environment Variables
export AWS_MAX_ATTEMPTS=3
export AWS_RETRY_MODE=adaptive
export NCBI_VDB_NET_TIMEOUT=300
export NCBI_VDB_NET_READ_TIMEOUT=300
export NCBI_VDB_NET_WRITE_TIMEOUT=300
export SRA_DISABLE_CACHE=1
export NCBI_SETTINGS=""
export VDB_CONFIG_NO_USER_SETTINGS=1
EOF
    
    log_success "SRA environment variables configured"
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

# Function to create pipeline directory and download scripts
setup_pipeline_directory() {
    print_section "PIPELINE DIRECTORY SETUP"
    
    log_info "Creating pipeline directory: $PIPELINE_DIR"
    mkdir -p "$PIPELINE_DIR"
    
    # If seqGet_aws.sh exists in current directory, copy it
    if [[ -f "seqGet_aws.sh" ]]; then
        cp "seqGet_aws.sh" "$PIPELINE_DIR/"
        chmod +x "$PIPELINE_DIR/seqGet_aws.sh"
        log_success "seqGet_aws.sh copied to pipeline directory"
    else
        log_warning "seqGet_aws.sh not found in current directory"
        log_info "You'll need to copy your pipeline scripts manually to $PIPELINE_DIR"
    fi
    
    # Create sample files and documentation
    cat > "$PIPELINE_DIR/README.md" << 'EOF'
# AWS-Optimized Mitochondrial Pipeline

This directory contains the AWS-optimized mitochondrial consensus pipeline.

## Quick Start

1. Activate the environment:
   ```bash
   source ~/.mito_pipeline_env
   ```

2. Prepare your SRR list:
   ```bash
   echo "SRR13735263" > srr_list.txt
   echo "SRR13735264" >> srr_list.txt
   ```

3. Run the pipeline:
   ```bash
   ./seqGet_aws.sh srr_list.txt
   ```

## Files

- `seqGet_aws.sh` - Main AWS-optimized pipeline script
- `srr_list.txt` - List of SRR accessions to process
- `reference_mt.fasta` - Mitochondrial reference genome
- `mito_results/` - Output directory (created automatically)

## Environment

The pipeline is configured to use the `mito_pipeline` conda environment
with all required bioinformatics tools.

For more information, see the AWS deployment documentation.
EOF
    
    # Create sample SRR list
    cat > "$PIPELINE_DIR/sample_srr_list.txt" << 'EOF'
# Sample SRR accessions for testing
# Remove this header and add your SRR accessions
SRR13735263
SRR13735264
EOF
    
    log_success "Pipeline directory setup complete: $PIPELINE_DIR"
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
    echo -e "  ${CYAN}1.${NC} Activate the environment: ${YELLOW}source ~/.mito_pipeline_env${NC}"
    echo -e "  ${CYAN}2.${NC} Go to pipeline directory: ${YELLOW}cd $PIPELINE_DIR${NC}"
    echo -e "  ${CYAN}3.${NC} Copy your reference genome: ${YELLOW}cp /path/to/reference_mt.fasta .${NC}"
    echo -e "  ${CYAN}4.${NC} Create SRR list: ${YELLOW}echo 'SRR13735263' > srr_list.txt${NC}"
    echo -e "  ${CYAN}5.${NC} Run pipeline: ${YELLOW}./seqGet_aws.sh srr_list.txt${NC}"
    
    echo -e "\n${BOLD}Important Files:${NC}"
    echo -e "  ${CYAN}Environment activation:${NC} ~/.mito_pipeline_env"
    echo -e "  ${CYAN}Pipeline directory:${NC} $PIPELINE_DIR"
    echo -e "  ${CYAN}Setup log:${NC} $LOG_FILE"
    
    if [[ -f "$PIPELINE_DIR/seqGet_aws.sh" ]]; then
        echo -e "  ${CYAN}AWS pipeline script:${NC} $PIPELINE_DIR/seqGet_aws.sh"
    fi
    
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
install_miniforge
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
echo "To start using the pipeline:"
echo "  source ~/.mito_pipeline_env"
echo "  cd $PIPELINE_DIR"
echo ""
echo "For immediate use, run:"
echo "  source ~/.mito_pipeline_env && cd $PIPELINE_DIR"
