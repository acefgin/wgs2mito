#!/bin/bash
# Container Entrypoint for AWS-Optimized Mitochondrial Pipeline
# 
# This script handles container initialization, AWS configuration,
# and provides multiple operation modes for the pipeline.

set -euo pipefail

# Colors and formatting
export RED='\033[0;31m'
export GREEN='\033[0;32m'
export YELLOW='\033[1;33m'
export BLUE='\033[0;34m'
export CYAN='\033[0;36m'
export NC='\033[0m'
export BOLD='\033[1m'

print_header() {
    echo -e "${CYAN}============================================================${NC}"
    echo -e "${CYAN}🧬 AWS-Optimized Mitochondrial Pipeline Container${NC}"
    echo -e "${CYAN}============================================================${NC}"
}

print_usage() {
    echo "Usage: docker run [options] mito-pipeline-aws <command> [args]"
    echo ""
    echo "Commands:"
    echo "  process <srr_list>     - Process SRR list with full pipeline"
    echo "  process-single <srr>   - Process single SRR accession"
    echo "  interactive           - Start interactive bash session"
    echo "  benchmark             - Run performance benchmarks"
    echo "  monitor               - Start monitoring dashboard"
    echo "  help                  - Show this help message"
    echo ""
    echo "Examples:"
    echo "  # Process SRR list"
    echo "  docker run --rm -v \$(pwd)/data:/data mito-pipeline-aws process /data/srr_list.txt"
    echo ""
    echo "  # Interactive mode"
    echo "  docker run --rm -it -v \$(pwd)/data:/data mito-pipeline-aws interactive"
    echo ""
    echo "  # AWS ECS with task definition"
    echo "  docker run --rm -e AWS_DEFAULT_REGION=us-east-1 mito-pipeline-aws process /data/srr_list.txt"
    echo ""
    echo "Environment Variables:"
    echo "  PARALLEL_JOBS         - Number of parallel SRR processes (default: $(nproc))"
    echo "  THREADS_PER_JOB       - Threads per process (default: 2)"
    echo "  AWS_DEFAULT_REGION    - AWS region (default: us-east-1)"
    echo "  FAST_STORAGE_PATH     - Path for temporary files (default: /pipeline/results)"
    echo "  S3_BACKUP_BUCKET      - S3 bucket for result backup"
    echo "  ENABLE_MONITORING     - Enable CloudWatch monitoring (default: true)"
}

# Initialize container environment
init_container() {
    echo -e "${BLUE}🔧 Initializing container environment...${NC}"
    
    # Source micromamba environment
    eval "$(micromamba shell hook --shell bash)"
    micromamba activate base
    
    # Create necessary directories
    mkdir -p /pipeline/{results,logs,temp}
    
    # Always use the mounted volume for all temporary files and cache
    # This ensures everything goes to /mnt/data/results on the host
    export FAST_STORAGE_PATH="${FAST_STORAGE_PATH:-/pipeline/results}"
    export TMPDIR="$FAST_STORAGE_PATH/temp"
    export TMP="$FAST_STORAGE_PATH/temp"
    export TEMP="$FAST_STORAGE_PATH/temp"
    
    # Create all necessary subdirectories in the mounted volume
    mkdir -p "$FAST_STORAGE_PATH"/{temp,sra-cache,logs,bam,mito_fasta,vcf,qc}
    mkdir -p "$TMPDIR"
    
    # Export additional environment variables for pipeline scripts
    export SRA_CACHE_DIR="$FAST_STORAGE_PATH/sra-cache"
    export PIPELINE_LOGS_DIR="$FAST_STORAGE_PATH/logs"
    
    echo "Container using mounted volume for all files: $FAST_STORAGE_PATH"
    echo "Temporary directory: $TMPDIR"
    echo "SRA cache directory: $SRA_CACHE_DIR"
    echo "Pipeline logs directory: $PIPELINE_LOGS_DIR"
    
    # Configure fasterq-dump specific temp directory
    export FASTERQ_TEMP_DIR="$TMPDIR/fasterq"
    mkdir -p "$FASTERQ_TEMP_DIR"
    
    # Set SRA toolkit temporary directory environment variables to prevent
    # fasterq-dump from creating temp directories in /pipeline/
    export VDB_CONFIG="$TMPDIR"
    export VDB_TEMPDIR="$FASTERQ_TEMP_DIR"
    export NCBI_VDB_CACHE_SIZE="2g"
    export NCBI_VDB_TMPDIR="$FASTERQ_TEMP_DIR"
    
    echo "fasterq-dump temp directory: $FASTERQ_TEMP_DIR"
    echo "VDB temporary directory: $VDB_TEMPDIR"
    
    # Configure resource allocation based on container limits
    configure_resources
    
    # Set up AWS credentials if available
    configure_aws
    
    # Configure SRA tools
    configure_sra_tools
    
    echo -e "${GREEN}✓ Container initialized successfully${NC}"
}

configure_resources() {
    local available_cores=$(nproc)
    local available_memory_gb=$(free -g | awk '/^Mem:/{print $2}')
    
    # Auto-configure based on available resources
    if [[ -z "${PARALLEL_JOBS:-}" ]]; then
        if [[ $available_cores -ge 16 ]]; then
            export PARALLEL_JOBS=8
        elif [[ $available_cores -ge 8 ]]; then
            export PARALLEL_JOBS=4
        elif [[ $available_cores -ge 4 ]]; then
            export PARALLEL_JOBS=2
        else
            export PARALLEL_JOBS=1
        fi
    fi
    
    if [[ -z "${THREADS_PER_JOB:-}" ]]; then
        export THREADS_PER_JOB=$((available_cores / PARALLEL_JOBS))
        export THREADS_PER_JOB=$((THREADS_PER_JOB > 1 ? THREADS_PER_JOB : 1))
    fi
    
    echo -e "  ${CYAN}Resource Configuration:${NC}"
    echo -e "    Available cores: $available_cores"
    echo -e "    Available memory: ${available_memory_gb}GB"
    echo -e "    Parallel jobs: $PARALLEL_JOBS"
    echo -e "    Threads per job: $THREADS_PER_JOB"
}

configure_aws() {
    echo -e "  ${CYAN}AWS Configuration:${NC}"
    
    # Check AWS credentials
    if aws sts get-caller-identity >/dev/null 2>&1; then
        echo -e "    ${GREEN}✓ AWS credentials configured${NC}"
        export AWS_AVAILABLE=true
        
        # Get current region
        local region=$(aws configure get region 2>/dev/null || echo "${AWS_DEFAULT_REGION:-us-east-1}")
        export AWS_DEFAULT_REGION="$region"
        echo -e "    Region: $region"
        
        # Check for ECS task metadata (if running in ECS)
        if [[ -n "${AWS_CONTAINER_CREDENTIALS_RELATIVE_URI:-}" ]]; then
            echo -e "    ${CYAN}Running in AWS ECS/Fargate${NC}"
            export RUNNING_IN_ECS=true
        fi
        
        # Check for EC2 metadata (if running on EC2)
        if curl -s --connect-timeout 2 http://169.254.169.254/latest/meta-data/ >/dev/null 2>&1; then
            local instance_type=$(curl -s http://169.254.169.254/latest/meta-data/instance-type 2>/dev/null || echo "unknown")
            echo -e "    Running on EC2: $instance_type"
            export RUNNING_IN_EC2=true
        fi
    else
        echo -e "    ${YELLOW}⚠ AWS credentials not configured${NC}"
        export AWS_AVAILABLE=false
    fi
}

configure_sra_tools() {
    echo -e "  ${CYAN}SRA Tools Configuration:${NC}"
    
    # Configure for container environment to use mounted volume
    export VDB_CONFIG_NO_USER_SETTINGS=1
    export NCBI_SETTINGS=""
    
    # Set SRA cache to mounted volume instead of temp directory to persist data outside container
    local sra_cache_dir="/pipeline/results/sra_cache"
    mkdir -p "$sra_cache_dir"
    export SRA_CACHE="$sra_cache_dir"
    
    # Set cache to mounted volume directory (ensures cache goes to /mnt/data/results on host)
    local sra_cache_dir="$FAST_STORAGE_PATH/sra-cache"
    if command -v vdb-config >/dev/null 2>&1; then
        vdb-config --set /repository/user/main/public/root="$sra_cache_dir" >/dev/null 2>&1 || true
        vdb-config --set /repository/user/main/public/disabled="true" >/dev/null 2>&1 || true
        echo -e "    ${GREEN}✓ SRA tools configured for container (cache: $sra_cache_dir)${NC}"
    else
        echo -e "    ${YELLOW}⚠ vdb-config not available${NC}"
    fi
    
    echo -e "    ${CYAN}SRA cache directory: $sra_cache_dir${NC}"
}

# Process SRR list
process_srr_list() {
    local srr_file="$1"
    
    if [[ ! -f "$srr_file" ]]; then
        echo -e "${RED}Error: SRR list file not found: $srr_file${NC}"
        return 1
    fi
    
    echo -e "${BLUE}🚀 Starting pipeline processing...${NC}"
    echo -e "  SRR list: $srr_file"
    echo -e "  Output directory: $FAST_STORAGE_PATH"
    
    # Ensure reference genome is available in mounted volume for persistence
    local ref_dest="$FAST_STORAGE_PATH/reference"
    mkdir -p "$ref_dest"
    
    # Check multiple possible reference locations (prioritize mounted reference)
    if [[ -f "/pipeline/reference/reference_mt.fasta" ]]; then
        # Reference already mounted via volume, just ensure it's accessible
        echo -e "  ${GREEN}✓ Reference genome available via mounted volume${NC}"
        echo -e "    Source: /pipeline/reference/reference_mt.fasta"
    elif [[ -f "/pipeline/reference_source/reference_mt.fasta" ]]; then
        cp "/pipeline/reference_source/reference_mt.fasta" "$ref_dest/"
        if [[ -f "/pipeline/reference_source/reference_mt.fasta.fai" ]]; then
            cp "/pipeline/reference_source/reference_mt.fasta.fai" "$ref_dest/"
        fi
        echo -e "  ${GREEN}✓ Reference genome copied to mounted volume${NC}"
        echo -e "    Destination: $ref_dest/reference_mt.fasta"
    elif [[ -f "/data/reference_mt.fasta" ]]; then
        cp "/data/reference_mt.fasta" "$ref_dest/"
        echo -e "  ${GREEN}✓ Reference genome copied from /data to mounted volume${NC}"
        echo -e "    Destination: $ref_dest/reference_mt.fasta"
    else
        echo -e "  ${YELLOW}⚠ No reference genome found${NC}"
        echo -e "  ${YELLOW}  Checked: /pipeline/reference/, /pipeline/reference_source/, and /data/${NC}"
        echo -e "  ${YELLOW}  Pipeline may fail if reference is required${NC}"
    fi
    
    # Start monitoring if enabled
    if [[ "${ENABLE_MONITORING:-true}" == "true" ]]; then
        /pipeline/scripts/monitor_container.sh &
        local monitor_pid=$!
        echo -e "  ${GREEN}✓ Monitoring started (PID: $monitor_pid)${NC}"
    fi
    
    # Run the AWS-optimized pipeline
    cd /pipeline
    exec /pipeline/scripts/seqGet_aws.sh "$srr_file"
}

# Process single SRR
process_single_srr() {
    local srr="$1"
    
    echo -e "${BLUE}🚀 Processing single SRR: $srr${NC}"
    
    # Create temporary SRR list
    echo "$srr" > /tmp/single_srr.txt
    
    process_srr_list "/tmp/single_srr.txt"
}

# Interactive mode
interactive_mode() {
    echo -e "${BLUE}🔧 Starting interactive mode...${NC}"
    echo -e "${CYAN}Available commands:${NC}"
    echo -e "  seqGet_aws.sh <srr_list>  - Run pipeline"
    echo -e "  monitor_container.sh      - Start monitoring"
    echo -e "  benchmark                 - Run benchmarks"
    echo -e "  aws --version             - Check AWS CLI"
    echo -e "  samtools --version        - Check tools"
    echo ""
    echo -e "${YELLOW}Working directory: /pipeline${NC}"
    echo -e "${YELLOW}Data directory: /data${NC}"
    echo -e "${YELLOW}Results directory: $FAST_STORAGE_PATH${NC}"
    
    cd /pipeline
    exec /bin/bash
}

# Run benchmarks
run_benchmark() {
    echo -e "${BLUE}🏃 Running container benchmarks...${NC}"
    
    /pipeline/scripts/benchmark_container.sh
}

# Start monitoring dashboard
start_monitoring() {
    echo -e "${BLUE}📊 Starting monitoring dashboard...${NC}"
    
    exec /pipeline/scripts/monitor_container.sh
}

# Create health check script
create_healthcheck() {
    cat > /pipeline/scripts/container_healthcheck.sh << 'EOF'
#!/bin/bash
# Container health check

# Check if micromamba environment is active
if ! command -v samtools >/dev/null 2>&1; then
    echo "Health check failed: samtools not available"
    exit 1
fi

# Check if required directories exist
if [[ ! -d "/pipeline/results" ]]; then
    echo "Health check failed: results directory missing"
    exit 1
fi

# Check available disk space
available_space=$(df /pipeline | tail -1 | awk '{print $4}')
if [[ $available_space -lt 1000000 ]]; then  # Less than 1GB
    echo "Health check failed: low disk space"
    exit 1
fi

echo "Health check passed"
exit 0
EOF
    chmod +x /pipeline/scripts/container_healthcheck.sh
}

# Main execution
main() {
    print_header
    
    # Create health check script
    create_healthcheck
    
    # Initialize container
    init_container
    
    local command="${1:-help}"
    
    case "$command" in
        "process")
            if [[ -z "${2:-}" ]]; then
                echo -e "${RED}Error: SRR list file required${NC}"
                print_usage
                exit 1
            fi
            process_srr_list "$2"
            ;;
        "process-single")
            if [[ -z "${2:-}" ]]; then
                echo -e "${RED}Error: SRR accession required${NC}"
                print_usage
                exit 1
            fi
            process_single_srr "$2"
            ;;
        "interactive")
            interactive_mode
            ;;
        "benchmark")
            run_benchmark
            ;;
        "monitor")
            start_monitoring
            ;;
        "help"|"--help"|"-h")
            print_usage
            ;;
        *)
            echo -e "${RED}Error: Unknown command '$command'${NC}"
            print_usage
            exit 1
            ;;
    esac
}

# Execute main function with all arguments
main "$@"
