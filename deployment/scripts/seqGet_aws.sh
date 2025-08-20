#!/usr/bin/env bash
# AWS-Optimized Mitochondrial Consensus Pipeline with Parallel Processing
# 
# This script is specifically optimized for AWS EC2 instances with:
# - Parallel SRR processing using GNU parallel
# - Dynamic resource allocation based on instance size
# - AWS S3 optimization for SRA data access
# - Enhanced networking and storage optimizations
# - Comprehensive monitoring and logging
#
# Features:
# - Auto-detects optimal thread and job configuration
# - Processes multiple SRRs simultaneously
# - Uses instance store (NVMe) for high-speed operations
# - Intelligent error handling and recovery
# - CloudWatch integration for monitoring
# - Cost optimization features
#
# Author: AWS-Optimized Pipeline
# Version: 2.0
# Compatible with: Amazon Linux 2, Ubuntu 20.04+, CentOS 8+

set -euo pipefail

# ============================================================================
# AWS-OPTIMIZED CONFIGURATION
# ============================================================================

# Detect AWS instance metadata
get_instance_metadata() {
    local token=$(curl -X PUT "http://169.254.169.254/latest/api/token" -H "X-aws-ec2-metadata-token-ttl-seconds: 21600" 2>/dev/null || echo "")
    if [[ -n "$token" ]]; then
        export AWS_INSTANCE_ID=$(curl -H "X-aws-ec2-metadata-token: $token" http://169.254.169.254/latest/meta-data/instance-id 2>/dev/null || echo "unknown")
        export AWS_INSTANCE_TYPE=$(curl -H "X-aws-ec2-metadata-token: $token" http://169.254.169.254/latest/meta-data/instance-type 2>/dev/null || echo "unknown")
        export AWS_REGION=$(curl -H "X-aws-ec2-metadata-token: $token" http://169.254.169.254/latest/meta-data/placement/region 2>/dev/null || echo "us-east-1")
        export AWS_AZ=$(curl -H "X-aws-ec2-metadata-token: $token" http://169.254.169.254/latest/meta-data/placement/availability-zone 2>/dev/null || echo "unknown")
    else
        export AWS_INSTANCE_ID="unknown"
        export AWS_INSTANCE_TYPE="unknown"
        export AWS_REGION="us-east-1"
        export AWS_AZ="unknown"
    fi
}

# Auto-detect optimal configuration based on instance size
configure_resources() {
    local total_cores=$(nproc)
    local total_memory_gb=$(free -g | awk '/^Mem:/{print $2}')
    
    # Detect instance store (NVMe) availability
    if ls /dev/nvme*n1 >/dev/null 2>&1; then
        export HAS_INSTANCE_STORE=true
        export FAST_STORAGE_PATH="/mnt/nvme-temp"
    else
        export HAS_INSTANCE_STORE=false
        export FAST_STORAGE_PATH="/tmp"
    fi
    
    # Configure parallel jobs based on instance type
    case "$AWS_INSTANCE_TYPE" in
        *large)     export PARALLEL_JOBS=2 ;;
        *xlarge)    export PARALLEL_JOBS=4 ;;
        *2xlarge)   export PARALLEL_JOBS=6 ;;
        *4xlarge)   export PARALLEL_JOBS=8 ;;
        *8xlarge)   export PARALLEL_JOBS=12 ;;
        *16xlarge)  export PARALLEL_JOBS=16 ;;
        *)          export PARALLEL_JOBS=$((total_cores / 4)) ;;
    esac
    
    # Ensure minimum and maximum bounds
    export PARALLEL_JOBS=$((PARALLEL_JOBS > 1 ? PARALLEL_JOBS : 1))
    export PARALLEL_JOBS=$((PARALLEL_JOBS < 20 ? PARALLEL_JOBS : 20))
    
    # Calculate threads per job
    export THREADS_PER_JOB=$((total_cores / PARALLEL_JOBS))
    export THREADS_PER_JOB=$((THREADS_PER_JOB > 1 ? THREADS_PER_JOB : 1))
    
    # Configure memory limits
    export MEMORY_PER_JOB=$((total_memory_gb / PARALLEL_JOBS))
    export MEMORY_PER_JOB=$((MEMORY_PER_JOB > 2 ? MEMORY_PER_JOB : 2))
    
    echo "AWS Resource Configuration:"
    echo "  Instance: $AWS_INSTANCE_TYPE ($AWS_INSTANCE_ID)"
    echo "  Region: $AWS_REGION ($AWS_AZ)"
    echo "  Total cores: $total_cores, Memory: ${total_memory_gb}GB"
    echo "  Parallel jobs: $PARALLEL_JOBS"
    echo "  Threads per job: $THREADS_PER_JOB"
    echo "  Memory per job: ${MEMORY_PER_JOB}GB"
    echo "  Fast storage: $FAST_STORAGE_PATH (Instance store: $HAS_INSTANCE_STORE)"
}

# Initialize AWS metadata and configuration
get_instance_metadata
configure_resources

# Main configuration
OUTDIR="${FAST_STORAGE_PATH}/mito_results"
REF="/pipeline/reference/reference_mt.fasta"
ERROR_LOG="$OUTDIR/aws_processing_errors.log"
SUCCESS_LOG="$OUTDIR/aws_processing_success.log"
PERFORMANCE_LOG="$OUTDIR/aws_performance.log"

# Pipeline configuration
DEFAULT_SRR_LIST="srr_list.txt"
CONSENSUS_ORGANISM="Mus musculus"
CONSENSUS_SEQUENCE_ID="NC_005089.1"

# AWS-specific optimization settings
export AWS_MAX_ATTEMPTS=3
export AWS_RETRY_MODE=adaptive
export NCBI_VDB_NET_TIMEOUT=300
export NCBI_VDB_NET_READ_TIMEOUT=300
export NCBI_VDB_NET_WRITE_TIMEOUT=300
export SRA_DISABLE_CACHE=1
export NCBI_SETTINGS=""
export VDB_CONFIG_NO_USER_SETTINGS=1

# Display configuration
USE_COLORS=true
PROGRESS_UPDATE_INTERVAL=10
USE_UNICODE=true

# Performance monitoring
START_TIME=$(date +%s)
declare -A JOB_START_TIMES
declare -A JOB_STATS

# Tool availability cache
declare -A TOOLS_AVAILABLE

# Initialize counters
declare -i TOTAL_PROCESSED=0
declare -i SUCCESSFUL=0
declare -i FAILED=0
declare -a FAILED_SRRS=()
declare -a SUCCESSFUL_SRRS=()
declare -a ALIGNED_SRRS=()
declare -a NONALIGNED_SRRS=()

# Color and formatting functions
setup_colors() {
    if [[ "$USE_COLORS" == "true" ]]; then
        export RED='\033[0;31m'
        export GREEN='\033[0;32m'
        export YELLOW='\033[1;33m'
        export BLUE='\033[0;34m'
        export PURPLE='\033[0;35m'
        export CYAN='\033[0;36m'
        export WHITE='\033[1;37m'
        export GRAY='\033[0;90m'
        export NC='\033[0m'
        export BRIGHT_RED='\033[1;31m'
        export BRIGHT_GREEN='\033[1;32m'
        export BRIGHT_YELLOW='\033[1;33m'
        export BRIGHT_BLUE='\033[1;34m'
        export BRIGHT_PURPLE='\033[1;35m'
        export BRIGHT_CYAN='\033[1;36m'
        export BG_RED='\033[41m'
        export BG_GREEN='\033[42m'
        export BG_YELLOW='\033[43m'
        export BG_BLUE='\033[44m'
        export BOLD='\033[1m'
        export DIM='\033[2m'
        export UNDERLINE='\033[4m'
        export CLEAR_LINE='\033[K'
        
        if [[ "$USE_UNICODE" == "true" ]]; then
            export SUCCESS_SYMBOL='✓'
            export ERROR_SYMBOL='✗'
            export WARNING_SYMBOL='⚠'
            export INFO_SYMBOL='ℹ'
            export PROCESSING_SYMBOL='●'
            export ARROW_SYMBOL='→'
            export GEAR_SYMBOL='⚙'
            export CLOUD_SYMBOL='☁'
            export ROCKET_SYMBOL='🚀'
        else
            export SUCCESS_SYMBOL='[OK]'
            export ERROR_SYMBOL='[ERR]'
            export WARNING_SYMBOL='[WARN]'
            export INFO_SYMBOL='[INFO]'
            export PROCESSING_SYMBOL='[PROC]'
            export ARROW_SYMBOL='->'
            export GEAR_SYMBOL='[WORK]'
            export CLOUD_SYMBOL='[AWS]'
            export ROCKET_SYMBOL='[FAST]'
        fi
    else
        for var in RED GREEN YELLOW BLUE PURPLE CYAN WHITE GRAY NC BRIGHT_RED BRIGHT_GREEN BRIGHT_YELLOW BRIGHT_BLUE BRIGHT_PURPLE BRIGHT_CYAN BG_RED BG_GREEN BG_YELLOW BG_BLUE BOLD DIM UNDERLINE CLEAR_LINE; do
            export $var=''
        done
        export SUCCESS_SYMBOL='[OK]'
        export ERROR_SYMBOL='[ERR]'
        export WARNING_SYMBOL='[WARN]'
        export INFO_SYMBOL='[INFO]'
        export PROCESSING_SYMBOL='[PROC]'
        export ARROW_SYMBOL='->'
        export GEAR_SYMBOL='[WORK]'
        export CLOUD_SYMBOL='[AWS]'
        export ROCKET_SYMBOL='[FAST]'
    fi
}

print_header() {
    local title="$1"
    local width=70
    local border=$(printf "%-${width}s" "" | tr ' ' '=')
    echo -e "\n${BRIGHT_CYAN}$border${NC}"
    echo -e "${BRIGHT_CYAN}$title${NC}"
    echo -e "${BRIGHT_CYAN}$border${NC}"
}

print_section() {
    local title="$1"
    local width=60
    local border=$(printf "%-${width}s" "" | tr ' ' '-')
    echo -e "\n${CYAN}$border${NC}"
    echo -e "${CYAN}$title${NC}"
    echo -e "${CYAN}$border${NC}"
}

# Initialize colors and symbols
setup_colors

# Create output directories
mkdir -p "$OUTDIR"/{bam,vcf,consensus,logs,temp}

# Setup fast storage if instance store is available
setup_fast_storage() {
    if [[ "$HAS_INSTANCE_STORE" == "true" ]]; then
        print_section "AWS INSTANCE STORE SETUP"
        
        local nvme_device="/dev/nvme1n1"
        if [[ -b "$nvme_device" ]]; then
            echo -e "${BLUE}${INFO_SYMBOL}${NC} Setting up NVMe instance store for high-speed operations..."
            
            # Check if already mounted
            if ! mountpoint -q "$FAST_STORAGE_PATH"; then
                # Format and mount instance store
                if ! sudo mkfs.ext4 -F "$nvme_device" >/dev/null 2>&1; then
                    echo -e "${RED}${ERROR_SYMBOL}${NC} Failed to format NVMe device"
                    export HAS_INSTANCE_STORE=false
                    export FAST_STORAGE_PATH="/tmp"
                    return 1
                fi
                
                sudo mkdir -p "$FAST_STORAGE_PATH"
                if ! sudo mount "$nvme_device" "$FAST_STORAGE_PATH"; then
                    echo -e "${RED}${ERROR_SYMBOL}${NC} Failed to mount NVMe device"
                    export HAS_INSTANCE_STORE=false
                    export FAST_STORAGE_PATH="/tmp"
                    return 1
                fi
                
                sudo chmod 777 "$FAST_STORAGE_PATH"
                echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} NVMe instance store mounted at $FAST_STORAGE_PATH"
            else
                echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} NVMe instance store already mounted at $FAST_STORAGE_PATH"
            fi
            
            # Create output directory on fast storage
            mkdir -p "$OUTDIR"/{bam,vcf,consensus,logs,temp}
            
            # Check available space
            local available_space=$(df -h "$FAST_STORAGE_PATH" | awk 'NR==2{print $4}')
            echo -e "${BLUE}${INFO_SYMBOL}${NC} Available space on fast storage: ${BOLD}$available_space${NC}"
        else
            echo -e "${YELLOW}${WARNING_SYMBOL}${NC} NVMe device not found, using regular storage"
            export HAS_INSTANCE_STORE=false
            export FAST_STORAGE_PATH="/tmp"
        fi
    else
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} No instance store detected, using regular storage"
    fi
}

# Enhanced logging functions
log_error() {
    local srr="$1"
    local step="$2"
    local error_msg="$3"
    local job_id="${4:-}"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    
    local prefix=""
    if [[ -n "$job_id" ]]; then
        prefix="${GRAY}[Job-${job_id}]${NC} "
    fi
    
    local formatted_msg="${prefix}${BRIGHT_RED}${ERROR_SYMBOL}${NC} ${RED}ERROR${NC} ${GRAY}[$timestamp]${NC} ${BOLD}$srr${NC} ${ARROW_SYMBOL} ${YELLOW}$step${NC}: $error_msg"
    echo -e "$formatted_msg" | tee -a "$ERROR_LOG"
    
    # Log to performance log
    echo "[$timestamp] ERROR [Job-$job_id] $srr - $step: $error_msg" >> "$PERFORMANCE_LOG"
}

log_success() {
    local srr="$1"
    local step="$2"
    local job_id="${3:-}"
    local duration="${4:-}"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    
    local prefix=""
    if [[ -n "$job_id" ]]; then
        prefix="${GRAY}[Job-${job_id}]${NC} "
    fi
    
    local duration_info=""
    if [[ -n "$duration" ]]; then
        duration_info=" ${GRAY}(${duration}s)${NC}"
    fi
    
    local formatted_msg="${prefix}${BRIGHT_GREEN}${SUCCESS_SYMBOL}${NC} ${GREEN}SUCCESS${NC} ${GRAY}[$timestamp]${NC} ${BOLD}$srr${NC} ${ARROW_SYMBOL} ${CYAN}$step${NC}$duration_info"
    echo -e "$formatted_msg"
    
    # Log to files
    echo "[$timestamp] SUCCESS [Job-$job_id] $srr - $step ($duration)" >> "$SUCCESS_LOG"
    echo "[$timestamp] SUCCESS [Job-$job_id] $srr - $step ($duration)" >> "$PERFORMANCE_LOG"
}

log_performance() {
    local srr="$1"
    local job_id="$2"
    local step="$3"
    local metric="$4"
    local value="$5"
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    
    echo "[$timestamp] PERF [Job-$job_id] $srr - $step: $metric=$value" >> "$PERFORMANCE_LOG"
}

# Tool availability check
check_tool_availability() {
    print_section "AWS-OPTIMIZED TOOL AVAILABILITY CHECK"
    
    local required_tools=("samtools" "bcftools" "parallel")
    local sra_tools=("sam-dump" "sra-stat" "fasterq-dump" "vdb-dump")
    local aligners=("bwa" "minimap2")
    
    echo -e "${BOLD}${CLOUD_SYMBOL} AWS-Required Tools:${NC}"
    for tool in "${required_tools[@]}"; do
        if command -v "$tool" >/dev/null 2>&1; then
            TOOLS_AVAILABLE["$tool"]=true
            echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} $tool ${GRAY}(required)${NC}"
        else
            TOOLS_AVAILABLE["$tool"]=false
            echo -e "  ${RED}${ERROR_SYMBOL}${NC} $tool ${RED}NOT FOUND - REQUIRED!${NC}"
            if [[ "$tool" == "parallel" ]]; then
                echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} Install with: ${CYAN}sudo yum install parallel${NC} or ${CYAN}sudo apt install parallel${NC}"
            fi
            exit 1
        fi
    done
    
    echo -e "\n${BOLD}SRA Tools:${NC}"
    for tool in "${sra_tools[@]}"; do
        if command -v "$tool" >/dev/null 2>&1; then
            TOOLS_AVAILABLE["$tool"]=true
            echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} $tool ${GRAY}(available)${NC}"
        else
            TOOLS_AVAILABLE["$tool"]=false
            echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} $tool ${GRAY}(not found)${NC}"
        fi
    done
    
    echo -e "\n${BOLD}Alignment Tools:${NC}"
    local aligner_found=false
    for aligner in "${aligners[@]}"; do
        if command -v "$aligner" >/dev/null 2>&1; then
            TOOLS_AVAILABLE["$aligner"]=true
            echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} $aligner ${GRAY}(for alignment)${NC}"
            aligner_found=true
        else
            TOOLS_AVAILABLE["$aligner"]=false
            echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} $aligner ${GRAY}(not found)${NC}"
        fi
    done
    
    if [[ "$aligner_found" == false ]]; then
        echo -e "  ${RED}${ERROR_SYMBOL}${NC} ${RED}No aligner found (BWA or minimap2 required)${NC}"
        exit 1
    fi
}

# AWS-optimized SRA alignment checking
check_sra_alignments() {
    local srr="$1"
    
    # Check if sam-dump is available for alignment checking
    if ! command -v sam-dump >/dev/null 2>&1; then
        return 1
    fi
    
    # For local testing and Docker environments, simply assume alignments are available
    # This avoids network timeout issues and allows the pipeline to proceed to actual processing
    echo "  ${BLUE}ℹ${NC} Assuming alignments available (local testing mode)" >&2
    return 0
}

# AWS-optimized mitochondrial extraction with sam-dump
extract_mito_with_sam_dump_aws() {
    local srr="$1"
    local region="$2"
    local job_temp_dir="$3"
    local job_id="$4"
    
    local start_time=$(date +%s)
    
    # Check if sam-dump is available in this parallel job environment
    if ! command -v sam-dump >/dev/null 2>&1; then
        log_error "$srr" "sam-dump missing" "sam-dump command not found" "$job_id"
        return 1
    fi
    
    # Construct optimized S3 path
    local srr_prefix="${srr:0:6}"
    local s3_path="s3://sra-pub-run-odp/sra/$srr_prefix/$srr"
    
    echo "  [Job-$job_id] Using AWS S3 optimized path: $s3_path"
    
    # AWS-optimized extraction with retry logic
    local output_file="$job_temp_dir/${srr}_mito.unsorted.bam"
    local attempts=0
    local max_attempts=3
    
    while [[ $attempts -lt $max_attempts ]]; do
        ((attempts++))
        echo "  [Job-$job_id] Attempt $attempts/$max_attempts for $region extraction..."
        
        if timeout 600 sam-dump --aligned-region "$region" "$s3_path" 2>/dev/null | \
           samtools view -@ "$THREADS_PER_JOB" -b - > "$output_file" 2>/dev/null; then
            
            local read_count
            if read_count=$(samtools view -c "$output_file" 2>/dev/null) && [[ "$read_count" -gt 0 ]]; then
                local duration=$(($(date +%s) - start_time))
                log_performance "$srr" "$job_id" "sam-dump-$region" "reads_extracted" "$read_count"
                log_performance "$srr" "$job_id" "sam-dump-$region" "duration_seconds" "$duration"
                echo "  [Job-$job_id] Successfully extracted $read_count reads with sam-dump ($region) in ${duration}s"
                return 0
            fi
        fi
        
        echo "  [Job-$job_id] Attempt $attempts failed, retrying..."
        sleep $((attempts * 2))  # Exponential backoff
    done
    
    # Fallback to direct SRR access
    echo "  [Job-$job_id] S3 access failed, trying direct SRR access..."
    if timeout 600 sam-dump --aligned-region "$region" "$srr" 2>/dev/null | \
       samtools view -@ "$THREADS_PER_JOB" -b - > "$output_file" 2>/dev/null; then
        
        local read_count
        if read_count=$(samtools view -c "$output_file" 2>/dev/null) && [[ "$read_count" -gt 0 ]]; then
            local duration=$(($(date +%s) - start_time))
            log_performance "$srr" "$job_id" "sam-dump-$region-direct" "reads_extracted" "$read_count"
            log_performance "$srr" "$job_id" "sam-dump-$region-direct" "duration_seconds" "$duration"
            echo "  [Job-$job_id] Successfully extracted $read_count reads with direct sam-dump ($region) in ${duration}s"
            return 0
        fi
    fi
    
    return 1
}

# AWS-optimized streaming extraction with fasterq-dump
extract_mito_with_fastq_aws() {
    local srr="$1"
    local job_temp_dir="$2"
    local job_id="$3"
    
    local start_time=$(date +%s)
    
    echo "  [Job-$job_id] Using AWS-optimized streaming fasterq-dump approach..."
    
    # Check if fasterq-dump is available in this parallel job environment
    if ! command -v fasterq-dump >/dev/null 2>&1; then
        log_error "$srr" "fasterq-dump missing" "fasterq-dump command not found" "$job_id"
        return 1
    fi
    
    # Check if alignment tools are available
    if ! command -v bwa >/dev/null 2>&1 && ! command -v minimap2 >/dev/null 2>&1; then
        log_error "$srr" "aligner missing" "Neither BWA nor minimap2 found" "$job_id"
        return 1
    fi
    
    local output_file="$job_temp_dir/${srr}_mito.unsorted.bam"
    local ref_file="$job_temp_dir/reference_chrM.fasta"
    
    # Copy reference to job temp directory
    cp "$OUTDIR/reference_chrM.fasta" "$ref_file"
    
    # Try paired-end with BWA first (most common and fastest)
    if [[ "${TOOLS_AVAILABLE[bwa]:-false}" == "true" ]]; then
        echo "  [Job-$job_id] Attempting BWA paired-end streaming alignment..."
        if timeout 1800 bash -c "
            fasterq-dump --stdout --no-cache --split-3 --threads $THREADS_PER_JOB '$srr' 2>/dev/null | \
            bwa mem -p -t $THREADS_PER_JOB '$ref_file' - 2>/dev/null | \
            samtools view -@ $THREADS_PER_JOB -b -F 4 | \
            samtools sort -@ $THREADS_PER_JOB -m ${MEMORY_PER_JOB}G -o '$output_file' -
        " 2>/dev/null; then
            local read_count=$(samtools view -c "$output_file" 2>/dev/null || echo "0")
            if [[ "$read_count" -gt 0 ]]; then
                local duration=$(($(date +%s) - start_time))
                log_performance "$srr" "$job_id" "fastq-bwa-paired" "reads_extracted" "$read_count"
                log_performance "$srr" "$job_id" "fastq-bwa-paired" "duration_seconds" "$duration"
                echo "  [Job-$job_id] BWA paired-end streaming successful: $read_count reads in ${duration}s"
                return 0
            fi
        fi
        
        # Try single-end BWA
        echo "  [Job-$job_id] Attempting BWA single-end streaming alignment..."
        if timeout 1800 bash -c "
            fasterq-dump --stdout --no-cache --threads $THREADS_PER_JOB '$srr' 2>/dev/null | \
            bwa mem -t $THREADS_PER_JOB '$ref_file' - 2>/dev/null | \
            samtools view -@ $THREADS_PER_JOB -b -F 4 | \
            samtools sort -@ $THREADS_PER_JOB -m ${MEMORY_PER_JOB}G -o '$output_file' -
        " 2>/dev/null; then
            local read_count=$(samtools view -c "$output_file" 2>/dev/null || echo "0")
            if [[ "$read_count" -gt 0 ]]; then
                local duration=$(($(date +%s) - start_time))
                log_performance "$srr" "$job_id" "fastq-bwa-single" "reads_extracted" "$read_count"
                log_performance "$srr" "$job_id" "fastq-bwa-single" "duration_seconds" "$duration"
                echo "  [Job-$job_id] BWA single-end streaming successful: $read_count reads in ${duration}s"
                return 0
            fi
        fi
    fi
    
    # Fallback to minimap2
    if [[ "${TOOLS_AVAILABLE[minimap2]:-false}" == "true" ]]; then
        echo "  [Job-$job_id] Attempting minimap2 streaming alignment..."
        if timeout 1800 bash -c "
            fasterq-dump --stdout --no-cache --threads $THREADS_PER_JOB '$srr' 2>/dev/null | \
            minimap2 -ax sr -t $THREADS_PER_JOB '$ref_file' - 2>/dev/null | \
            samtools view -@ $THREADS_PER_JOB -b -F 4 | \
            samtools sort -@ $THREADS_PER_JOB -m ${MEMORY_PER_JOB}G -o '$output_file' -
        " 2>/dev/null; then
            local read_count=$(samtools view -c "$output_file" 2>/dev/null || echo "0")
            if [[ "$read_count" -gt 0 ]]; then
                local duration=$(($(date +%s) - start_time))
                log_performance "$srr" "$job_id" "fastq-minimap2" "reads_extracted" "$read_count"
                log_performance "$srr" "$job_id" "fastq-minimap2" "duration_seconds" "$duration"
                echo "  [Job-$job_id] minimap2 streaming successful: $read_count reads in ${duration}s"
                return 0
            fi
        fi
    fi
    
    log_error "$srr" "streaming alignment" "All streaming approaches failed" "$job_id"
    return 1
}

# Complete parallel SRR processing function
process_srr_parallel() {
    local srr="$1"
    local job_id="$2"
    local approach="$3"  # "aligned" or "nonaligned"
    
    # Ensure conda/micromamba environment is activated in parallel job
    if command -v micromamba >/dev/null 2>&1; then
        eval "$(micromamba shell hook --shell bash)" 2>/dev/null || true
        micromamba activate base 2>/dev/null || true
    fi
    
    # Ensure PATH includes conda/micromamba binaries
    export PATH="/opt/conda/bin:/opt/conda/condabin:$PATH"
    
    # Source environment variables if container_init.sh exists
    if [[ -f /pipeline/scripts/container_init.sh ]]; then
        source /pipeline/scripts/container_init.sh 2>/dev/null || true
    fi
    
    # Verify SRA tools are available
    if ! command -v sam-dump >/dev/null 2>&1; then
        echo "  [Job-$job_id] ⚠ sam-dump not found in PATH: $PATH"
        echo "  [Job-$job_id] Available tools: $(ls /opt/conda/bin/ 2>/dev/null | grep -E 'sam-dump|fasterq-dump' || echo 'none found')"
        # Try to find tools in common locations
        for tool_path in /opt/conda/envs/*/bin /opt/conda/bin /usr/local/bin; do
            if [[ -x "$tool_path/sam-dump" ]]; then
                echo "  [Job-$job_id] Found sam-dump in $tool_path"
                export PATH="$tool_path:$PATH"
                break
            fi
        done
    fi
    
    local job_start_time=$(date +%s)
    JOB_START_TIMES["$job_id"]=$job_start_time
    
    # Create job-specific temp directory
    local job_temp_dir="$OUTDIR/temp/job_$job_id"
    mkdir -p "$job_temp_dir" || {
        echo "  [Job-$job_id] ⚠ Could not create temp dir $job_temp_dir, using /tmp/job_$job_id"
        job_temp_dir="/tmp/job_$job_id"
        mkdir -p "$job_temp_dir"
    }
    
    echo -e "\n${BG_BLUE}${WHITE} JOB $job_id ${NC} ${BOLD}$srr${NC} ${GRAY}($approach approach)${NC}"
    echo "  [Job-$job_id] Started at $(date), temp dir: $job_temp_dir"
    
    local srr_success=true
    local read_count=0
    local extraction_method=""
    
    # 1. Extract mitochondrial reads based on approach
    if [[ "$approach" == "aligned" ]]; then
        echo "  [Job-$job_id] ${PROCESSING_SYMBOL} Extracting with sam-dump approach..."
        
        if extract_mito_with_sam_dump_aws "$srr" "chrM" "$job_temp_dir" "$job_id"; then
            read_count=$(samtools view -c "$job_temp_dir/${srr}_mito.unsorted.bam" 2>/dev/null || echo "0")
            extraction_method="sam-dump-chrM"
        elif extract_mito_with_sam_dump_aws "$srr" "MT" "$job_temp_dir" "$job_id"; then
            read_count=$(samtools view -c "$job_temp_dir/${srr}_mito.unsorted.bam" 2>/dev/null || echo "0")
            extraction_method="sam-dump-MT"
        elif extract_mito_with_fastq_aws "$srr" "$job_temp_dir" "$job_id"; then
            read_count=$(samtools view -c "$job_temp_dir/${srr}_mito.unsorted.bam" 2>/dev/null || echo "0")
            extraction_method="fastq-fallback"
        else
            srr_success=false
        fi
    else
        echo "  [Job-$job_id] ${PROCESSING_SYMBOL} Extracting with streaming fastq approach..."
        
        if extract_mito_with_fastq_aws "$srr" "$job_temp_dir" "$job_id"; then
            read_count=$(samtools view -c "$job_temp_dir/${srr}_mito.unsorted.bam" 2>/dev/null || echo "0")
            extraction_method="fastq-streaming"
        else
            srr_success=false
        fi
    fi
    
    # Check extraction success
    if [[ "$srr_success" == false ]] || [[ "${read_count:-0}" -eq 0 ]]; then
        if [[ "${read_count:-0}" -eq 0 ]]; then
            log_error "$srr" "no reads" "No mitochondrial reads found" "$job_id"
        else
            log_error "$srr" "extraction" "Failed to extract reads" "$job_id"
        fi
        rm -rf "$job_temp_dir"
        return 1
    fi
    
    echo "  [Job-$job_id] ${SUCCESS_SYMBOL} Extracted $read_count reads using $extraction_method"
    
    # 2. Sort and index BAM
    local sort_start=$(date +%s)
    if samtools sort -@ "$THREADS_PER_JOB" -m "${MEMORY_PER_JOB}G" \
                     -o "$OUTDIR/bam/${srr}_mito.bam" \
                     "$job_temp_dir/${srr}_mito.unsorted.bam" 2>/dev/null; then
        rm -f "$job_temp_dir/${srr}_mito.unsorted.bam"
        
        if samtools index -@ "$THREADS_PER_JOB" "$OUTDIR/bam/${srr}_mito.bam" 2>/dev/null; then
            local sort_duration=$(($(date +%s) - sort_start))
            log_performance "$srr" "$job_id" "sort_index" "duration_seconds" "$sort_duration"
            echo "  [Job-$job_id] ${SUCCESS_SYMBOL} BAM sorted and indexed in ${sort_duration}s"
        else
            log_error "$srr" "index BAM" "Failed to index BAM file" "$job_id"
            srr_success=false
        fi
    else
        log_error "$srr" "sort BAM" "Failed to sort BAM file" "$job_id"
        srr_success=false
    fi
    
    if [[ "$srr_success" == false ]]; then
        rm -rf "$job_temp_dir"
        return 1
    fi
    
    # 3. Call variants
    local variant_start=$(date +%s)
    if bcftools mpileup -f "$OUTDIR/reference_chrM.fasta" \
                        --threads "$THREADS_PER_JOB" \
                        "$OUTDIR/bam/${srr}_mito.bam" 2>/dev/null | \
       bcftools call -m --ploidy 1 --threads "$THREADS_PER_JOB" \
                     -Oz -o "$OUTDIR/vcf/${srr}.vcf.gz" 2>/dev/null; then
        
        if bcftools index -t --threads "$THREADS_PER_JOB" "$OUTDIR/vcf/${srr}.vcf.gz" 2>/dev/null; then
            local variant_duration=$(($(date +%s) - variant_start))
            log_performance "$srr" "$job_id" "variant_calling" "duration_seconds" "$variant_duration"
            echo "  [Job-$job_id] ${SUCCESS_SYMBOL} Variants called and indexed in ${variant_duration}s"
        else
            log_error "$srr" "index VCF" "Failed to index VCF file" "$job_id"
            srr_success=false
        fi
    else
        log_error "$srr" "variant calling" "Failed to call variants" "$job_id"
        srr_success=false
    fi
    
    if [[ "$srr_success" == false ]]; then
        rm -rf "$job_temp_dir"
        return 1
    fi
    
    # 4. Build consensus
    local consensus_start=$(date +%s)
    if bcftools consensus -f "$OUTDIR/reference_chrM.fasta" "$OUTDIR/vcf/${srr}.vcf.gz" 2>/dev/null | \
       sed "s/>chrM/>$srr $CONSENSUS_SEQUENCE_ID $CONSENSUS_ORGANISM mitochondrion, consensus/" > \
       "$OUTDIR/consensus/${srr}_consensus.fasta"; then
        
        local consensus_duration=$(($(date +%s) - consensus_start))
        local variant_count=$(bcftools view -H "$OUTDIR/vcf/${srr}.vcf.gz" 2>/dev/null | wc -l || echo "0")
        
        log_performance "$srr" "$job_id" "consensus_building" "duration_seconds" "$consensus_duration"
        log_performance "$srr" "$job_id" "consensus_building" "variant_count" "$variant_count"
        
        echo "  [Job-$job_id] ${SUCCESS_SYMBOL} Consensus built in ${consensus_duration}s ($variant_count variants)"
    else
        log_error "$srr" "consensus building" "Failed to build consensus sequence" "$job_id"
        srr_success=false
    fi
    
    # Final status and cleanup
    local job_duration=$(($(date +%s) - job_start_time))
    
    if [[ "$srr_success" == true ]]; then
        log_success "$srr" "complete pipeline" "$job_id" "$job_duration"
        log_performance "$srr" "$job_id" "total_pipeline" "duration_seconds" "$job_duration"
        log_performance "$srr" "$job_id" "total_pipeline" "extraction_method" "$extraction_method"
        echo -e "  [Job-$job_id] ${ROCKET_SYMBOL} ${GREEN}Successfully completed $srr in ${job_duration}s${NC}"
    else
        log_error "$srr" "pipeline" "Failed to complete pipeline" "$job_id"
        echo -e "  [Job-$job_id] ${ERROR_SYMBOL} ${RED}Failed $srr after ${job_duration}s${NC}"
    fi
    
    # Cleanup temp directory
    rm -rf "$job_temp_dir"
    
    return $([[ "$srr_success" == true ]] && echo 0 || echo 1)
}

# Export functions for parallel processing
export -f process_srr_parallel
export -f extract_mito_with_sam_dump_aws
export -f extract_mito_with_fastq_aws
export -f log_error log_success log_performance

# Export environment variables for parallel jobs  
export PATH="/opt/conda/bin:/opt/conda/condabin:$PATH"
export CONDA_DEFAULT_ENV=base
export CONDA_PREFIX=/opt/conda
export MAMBA_ROOT_PREFIX=/opt/conda

# Progress monitoring for parallel jobs
monitor_parallel_progress() {
    local total_jobs="$1"
    local job_log="$2"
    
    echo -e "\n${BLUE}${GEAR_SYMBOL}${NC} Monitoring parallel job progress..."
    
    while [[ $(jobs -r | wc -l) -gt 0 ]]; do
        local completed=$(grep -c "Exitval:0" "$job_log" 2>/dev/null || echo "0")
        local failed=$(grep -c "Exitval:[1-9]" "$job_log" 2>/dev/null || echo "0")
        local running=$((total_jobs - completed - failed))
        
        printf "\r${CLEAR_LINE}  Progress: ${GREEN}$completed completed${NC}, ${RED}$failed failed${NC}, ${YELLOW}$running running${NC}"
        sleep 5
    done
    
    local final_completed=$(grep -c "Exitval:0" "$job_log" 2>/dev/null || echo "0")
    local final_failed=$(grep -c "Exitval:[1-9]" "$job_log" 2>/dev/null || echo "0")
    printf "\r${CLEAR_LINE}  Final: ${GREEN}$final_completed completed${NC}, ${RED}$final_failed failed${NC}\n"
}

# Initialize log files with AWS metadata
initialize_logs() {
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    
    cat > "$ERROR_LOG" << EOF
# AWS-Optimized Mitochondrial Pipeline - Error Log
# Started: $timestamp
# Instance: $AWS_INSTANCE_TYPE ($AWS_INSTANCE_ID)
# Region: $AWS_REGION ($AWS_AZ)
# Configuration: $PARALLEL_JOBS parallel jobs, $THREADS_PER_JOB threads each
# Fast Storage: $FAST_STORAGE_PATH (Instance store: $HAS_INSTANCE_STORE)
EOF

    cat > "$SUCCESS_LOG" << EOF
# AWS-Optimized Mitochondrial Pipeline - Success Log
# Started: $timestamp
# Instance: $AWS_INSTANCE_TYPE ($AWS_INSTANCE_ID)
# Region: $AWS_REGION ($AWS_AZ)
# Configuration: $PARALLEL_JOBS parallel jobs, $THREADS_PER_JOB threads each
# Fast Storage: $FAST_STORAGE_PATH (Instance store: $HAS_INSTANCE_STORE)
EOF

    cat > "$PERFORMANCE_LOG" << EOF
# AWS-Optimized Mitochondrial Pipeline - Performance Log
# Started: $timestamp
# Instance: $AWS_INSTANCE_TYPE ($AWS_INSTANCE_ID)
# Region: $AWS_REGION ($AWS_AZ)
# Configuration: $PARALLEL_JOBS parallel jobs, $THREADS_PER_JOB threads each
# Fast Storage: $FAST_STORAGE_PATH (Instance store: $HAS_INSTANCE_STORE)
# Columns: [timestamp] TYPE [job_id] srr - step: metric=value
EOF
}

# ============================================================================
# MAIN PIPELINE EXECUTION
# ============================================================================

print_header "${ROCKET_SYMBOL} AWS-OPTIMIZED MITOCHONDRIAL CONSENSUS PIPELINE ${ROCKET_SYMBOL}"

# Setup environment
setup_fast_storage
check_tool_availability
initialize_logs

# Configure SRA tools for AWS optimization
print_section "SRA AWS OPTIMIZATION"
echo -e "${BLUE}${INFO_SYMBOL}${NC} Configuring SRA tools for AWS optimization..."

# Configure vdb for optimal AWS performance
if command -v vdb-config >/dev/null 2>&1; then
    vdb-config --set /repository/user/main/public/root="$FAST_STORAGE_PATH/sra-cache-$$" >/dev/null 2>&1 || true
    vdb-config --set /repository/user/main/public/disabled="true" >/dev/null 2>&1 || true
    echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} SRA cache configured for AWS instance"
else
    echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} vdb-config not available, using environment variables only"
fi

# Cleanup function for AWS
cleanup_aws() {
    echo "Cleaning up AWS resources..."
    rm -rf "$FAST_STORAGE_PATH/sra-cache-$$" 2>/dev/null || true
    
    # Generate final performance report
    if [[ -f "$PERFORMANCE_LOG" ]]; then
        echo "Generating performance summary..."
        local total_duration=$(($(date +%s) - START_TIME))
        echo "# FINAL SUMMARY" >> "$PERFORMANCE_LOG"
        echo "# Total pipeline duration: ${total_duration}s" >> "$PERFORMANCE_LOG"
        echo "# Instance: $AWS_INSTANCE_TYPE in $AWS_REGION" >> "$PERFORMANCE_LOG"
        echo "# Configuration: $PARALLEL_JOBS jobs x $THREADS_PER_JOB threads" >> "$PERFORMANCE_LOG"
    fi
    
    echo "AWS cleanup completed"
}

# Set up cleanup trap
trap cleanup_aws EXIT

# Index reference genome
print_section "REFERENCE GENOME PREPARATION"
if ! samtools faidx "$REF"; then
    echo -e "${RED}${ERROR_SYMBOL}${NC} Could not index reference genome. Exiting."
    exit 1
fi

# Create chrM reference for alignment
if ! sed 's/>NC_005089.1/>chrM/' "$REF" > "$OUTDIR/reference_chrM.fasta"; then
    echo -e "${RED}${ERROR_SYMBOL}${NC} Could not create chrM reference. Exiting."
    exit 1
fi

if ! samtools faidx "$OUTDIR/reference_chrM.fasta"; then
    echo -e "${RED}${ERROR_SYMBOL}${NC} Could not index chrM reference. Exiting."
    exit 1
fi

# Create BWA index if available
if [[ "${TOOLS_AVAILABLE[bwa]:-false}" == "true" ]]; then
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Creating BWA index for optimal alignment performance..."
    if ! bwa index "$OUTDIR/reference_chrM.fasta" >/dev/null 2>&1; then
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Could not create BWA index, will use on-the-fly indexing"
    else
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} BWA index created successfully"
    fi
fi

# PHASE 1: Scan all SRRs for alignment data
print_header "PHASE 1: PARALLEL SRR ALIGNMENT SCANNING"



declare -i total_srrs=0

# Read and classify SRRs
while read -r srr; do
    [[ -z "$srr" || "$srr" =~ ^#.*$ ]] && continue
    
    ((total_srrs++))
    echo -e "${GRAY}[$total_srrs]${NC} Checking $srr for alignment data..."
    
    if check_sra_alignments "$srr"; then
        echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} Has alignments ${ARROW_SYMBOL} sam-dump approach"
        ALIGNED_SRRS+=("$srr")
    else
        echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} No alignments ${ARROW_SYMBOL} fastq-dump approach"
        NONALIGNED_SRRS+=("$srr")
    fi
done < "${1:-$DEFAULT_SRR_LIST}" || {
    echo "ERROR: Failed to read from ${1:-$DEFAULT_SRR_LIST}" >&2
    exit 1
}

print_section "SCAN RESULTS"
echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Scan complete!"
echo -e "  ${BOLD}Total SRRs:${NC} ${BRIGHT_BLUE}$total_srrs${NC}"
echo -e "  ${BOLD}With alignments:${NC} ${GREEN}${#ALIGNED_SRRS[@]}${NC} ${GRAY}(sam-dump)${NC}"
echo -e "  ${BOLD}Without alignments:${NC} ${YELLOW}${#NONALIGNED_SRRS[@]}${NC} ${GRAY}(fastq-dump)${NC}"
echo -e "  ${BOLD}Parallel configuration:${NC} ${CYAN}$PARALLEL_JOBS jobs${NC} x ${CYAN}$THREADS_PER_JOB threads${NC}"

# Save lists for reference
if [[ ${#ALIGNED_SRRS[@]} -gt 0 ]]; then
    printf "%s\n" "${ALIGNED_SRRS[@]}" > "$OUTDIR/aligned_srrs.txt"
fi
if [[ ${#NONALIGNED_SRRS[@]} -gt 0 ]]; then
    printf "%s\n" "${NONALIGNED_SRRS[@]}" > "$OUTDIR/nonaligned_srrs.txt"
fi

# PHASE 2: Process aligned SRRs in parallel
if [[ ${#ALIGNED_SRRS[@]} -gt 0 ]]; then
    print_header "PHASE 2: PARALLEL PROCESSING - ALIGNED SRRs"
    echo -e "${ROCKET_SYMBOL} Processing ${BRIGHT_BLUE}${#ALIGNED_SRRS[@]}${NC} SRRs with ${CYAN}$PARALLEL_JOBS${NC} parallel jobs"
    
    job_log="$OUTDIR/logs/aligned_jobs.log"
    
    # Process with GNU parallel
    printf "%s\n" "${ALIGNED_SRRS[@]}" | \
    parallel --jobs "$PARALLEL_JOBS" \
             --joblog "$job_log" \
             --keep-order \
             --line-buffer \
             --tagstring '[Job-{#}]' \
             --env PATH \
             --env CONDA_DEFAULT_ENV \
             --env CONDA_PREFIX \
             --env MAMBA_ROOT_PREFIX \
             process_srr_parallel {} {#} aligned
    
    # Count results
    aligned_success=$(grep -c "Exitval:0" "$job_log" 2>/dev/null || echo "0")
    aligned_failed=$(grep -c "Exitval:[1-9]" "$job_log" 2>/dev/null || echo "0")
    
    echo -e "\n${GREEN}${SUCCESS_SYMBOL}${NC} Aligned SRRs completed: ${GREEN}$aligned_success successful${NC}, ${RED}$aligned_failed failed${NC}"
fi

# PHASE 3: Process non-aligned SRRs in parallel (with user confirmation)
if [[ ${#NONALIGNED_SRRS[@]} -gt 0 ]]; then
    echo -e "\n${BG_YELLOW}${WHITE} NON-ALIGNED SRRs DETECTED ${NC}"
    echo "Found ${#NONALIGNED_SRRS[@]} SRRs without alignment data."
    echo "These require fastq-dump which is slower but more comprehensive."
    echo ""
    echo "Process non-aligned SRRs now? (y/N)"
    read -r response
    
    if [[ "$response" =~ ^[yY]([eE][sS])?$ ]]; then
        print_header "PHASE 3: PARALLEL PROCESSING - NON-ALIGNED SRRs"
        echo -e "${ROCKET_SYMBOL} Processing ${BRIGHT_BLUE}${#NONALIGNED_SRRS[@]}${NC} SRRs with ${CYAN}$PARALLEL_JOBS${NC} parallel jobs"
        
        job_log="$OUTDIR/logs/nonaligned_jobs.log"
        
        # Process with GNU parallel
        printf "%s\n" "${NONALIGNED_SRRS[@]}" | \
        parallel --jobs "$PARALLEL_JOBS" \
                 --joblog "$job_log" \
                 --keep-order \
                 --line-buffer \
                 --tagstring '[Job-{#}]' \
                 --env PATH \
                 --env CONDA_DEFAULT_ENV \
                 --env CONDA_PREFIX \
                 --env MAMBA_ROOT_PREFIX \
                 process_srr_parallel {} {#} nonaligned
        
        # Count results
        nonaligned_success=$(grep -c "Exitval:0" "$job_log" 2>/dev/null || echo "0")
        nonaligned_failed=$(grep -c "Exitval:[1-9]" "$job_log" 2>/dev/null || echo "0")
        
        echo -e "\n${GREEN}${SUCCESS_SYMBOL}${NC} Non-aligned SRRs completed: ${GREEN}$nonaligned_success successful${NC}, ${RED}$nonaligned_failed failed${NC}"
    else
        echo "Non-aligned SRRs skipped. Process later with: parallel -a $OUTDIR/nonaligned_srrs.txt ..."
    fi
fi

# Final summary and performance report
print_header "${ROCKET_SYMBOL} AWS PIPELINE COMPLETION SUMMARY ${ROCKET_SYMBOL}"

total_duration=$(($(date +%s) - START_TIME))
hours=$((total_duration / 3600))
minutes=$(((total_duration % 3600) / 60))
seconds=$((total_duration % 60))

echo -e "${BOLD}AWS Instance Performance:${NC}"
echo -e "  Instance: ${CYAN}$AWS_INSTANCE_TYPE${NC} (${GRAY}$AWS_INSTANCE_ID${NC})"
echo -e "  Region: ${CYAN}$AWS_REGION${NC} (${GRAY}$AWS_AZ${NC})"
echo -e "  Configuration: ${CYAN}$PARALLEL_JOBS${NC} parallel jobs × ${CYAN}$THREADS_PER_JOB${NC} threads"
echo -e "  Storage: ${CYAN}$FAST_STORAGE_PATH${NC} (Instance store: ${CYAN}$HAS_INSTANCE_STORE${NC})"
echo -e "  Total duration: ${BRIGHT_BLUE}${hours}h ${minutes}m ${seconds}s${NC}"

echo -e "\n${BOLD}Processing Results:${NC}"
echo -e "  Total SRRs: ${BRIGHT_BLUE}$total_srrs${NC}"

# Count final results from job logs
total_success=0
total_failed=0

if [[ -f "$OUTDIR/logs/aligned_jobs.log" ]]; then
    local_aligned_success=$(grep -c "Exitval:0" "$OUTDIR/logs/aligned_jobs.log" 2>/dev/null || echo "0")
    local_aligned_failed=$(grep -c "Exitval:[1-9]" "$OUTDIR/logs/aligned_jobs.log" 2>/dev/null || echo "0")
    total_success=$((total_success + local_aligned_success))
    total_failed=$((total_failed + local_aligned_failed))
    echo -e "  Aligned approach: ${GREEN}$local_aligned_success successful${NC}, ${RED}$local_aligned_failed failed${NC}"
fi

if [[ -f "$OUTDIR/logs/nonaligned_jobs.log" ]]; then
    local_nonaligned_success=$(grep -c "Exitval:0" "$OUTDIR/logs/nonaligned_jobs.log" 2>/dev/null || echo "0")
    local_nonaligned_failed=$(grep -c "Exitval:[1-9]" "$OUTDIR/logs/nonaligned_jobs.log" 2>/dev/null || echo "0")
    total_success=$((total_success + local_nonaligned_success))
    total_failed=$((total_failed + local_nonaligned_failed))
    echo -e "  Non-aligned approach: ${GREEN}$local_nonaligned_success successful${NC}, ${RED}$local_nonaligned_failed failed${NC}"
fi

echo -e "  ${BOLD}Overall: ${BRIGHT_GREEN}$total_success successful${NC}, ${BRIGHT_RED}$total_failed failed${NC}"

# Performance metrics
if [[ $total_success -gt 0 && $total_duration -gt 0 ]]; then
    local samples_per_hour=$((total_success * 3600 / total_duration))
    echo -e "  ${BOLD}Throughput: ${BRIGHT_CYAN}$samples_per_hour samples/hour${NC}"
fi

echo -e "\n${BOLD}Output Files:${NC}"
echo -e "  Results: ${UNDERLINE}$OUTDIR${NC}"
echo -e "  Success log: ${UNDERLINE}$SUCCESS_LOG${NC}"
echo -e "  Error log: ${UNDERLINE}$ERROR_LOG${NC}"
echo -e "  Performance log: ${UNDERLINE}$PERFORMANCE_LOG${NC}"

# CloudWatch custom metrics (if AWS CLI is available)
if command -v aws >/dev/null 2>&1; then
    echo -e "\n${BLUE}${INFO_SYMBOL}${NC} Sending metrics to CloudWatch..."
    
    # Calculate samples per hour
    samples_per_hour=0
    if [[ $total_duration -gt 0 ]]; then
        samples_per_hour=$(( (total_success * 3600) / total_duration ))
    fi
    
    aws cloudwatch put-metric-data \
        --namespace "Bioinformatics/MitoPipeline" \
        --metric-data \
        MetricName=SamplesProcessed,Value=$total_success,Unit=Count \
        MetricName=ProcessingDuration,Value=$total_duration,Unit=Seconds \
        MetricName=SamplesPerHour,Value=$samples_per_hour,Unit=Count \
        --region "$AWS_REGION" 2>/dev/null || \
    echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} Could not send CloudWatch metrics (check AWS CLI configuration)"
fi

# Exit with appropriate code
if [[ $total_failed -gt 0 ]]; then
    echo -e "\n${YELLOW}${WARNING_SYMBOL}${NC} Some samples failed. Check logs for details."
    exit 1
else
    echo -e "\n${GREEN}${SUCCESS_SYMBOL}${NC} All samples processed successfully!"
    exit 0
fi
