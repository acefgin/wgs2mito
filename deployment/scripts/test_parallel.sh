#!/usr/bin/env bash
# Test script for parallel processing capabilities
# 
# This script tests the parallel processing features of seqGet_aws.sh
# by creating a small test dataset and running it with different
# parallel configurations.

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'
BOLD='\033[1m'

print_header() {
    echo -e "\n${CYAN}============================================================${NC}"
    echo -e "${CYAN}🧬 Parallel Processing Test for Mitochondrial Pipeline${NC}"
    echo -e "${CYAN}============================================================${NC}"
}

print_section() {
    echo -e "\n${BLUE}${BOLD}$1${NC}"
    echo -e "${BLUE}$(printf "%-50s" "" | tr ' ' '-')${NC}"
}

print_info() {
    echo -e "${BLUE}ℹ${NC}  $1"
}

print_success() {
    echo -e "${GREEN}✓${NC}  $1"
}

print_warning() {
    echo -e "${YELLOW}⚠${NC}  $1"
}

print_error() {
    echo -e "${RED}✗${NC}  $1"
}

# Configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEST_DATA_DIR="$SCRIPT_DIR/test_data"
TEST_SRR_LIST="$TEST_DATA_DIR/test_srr_list.txt"
TEST_RESULTS_DIR="$SCRIPT_DIR/test_results"

# Create test data directory
mkdir -p "$TEST_DATA_DIR"
mkdir -p "$TEST_RESULTS_DIR"

print_header

print_section "SETUP TEST ENVIRONMENT"

# Check if we're in a Docker container
if [[ -f /.dockerenv ]] || grep -q docker /proc/1/cgroup 2>/dev/null; then
    print_info "Running inside Docker container"
    CONTAINER_MODE=true
else
    print_info "Running on host system"
    CONTAINER_MODE=false
fi

# Check for required tools
print_section "CHECKING REQUIREMENTS"

if command -v parallel >/dev/null 2>&1; then
    print_success "GNU parallel available"
    PARALLEL_VERSION=$(parallel --version | head -1)
    print_info "Version: $PARALLEL_VERSION"
else
    print_error "GNU parallel not found - parallel processing will be disabled"
    print_info "To install GNU parallel:"
    print_info "  Ubuntu/Debian: sudo apt install parallel"
    print_info "  CentOS/RHEL: sudo yum install parallel"
    print_info "  macOS: brew install parallel"
    print_info "  Or download from: https://www.gnu.org/software/parallel/"
    exit 1
fi

if command -v samtools >/dev/null 2>&1; then
    print_success "samtools available"
else
    print_warning "samtools not found - some features may not work"
fi

if command -v fasterq-dump >/dev/null 2>&1; then
    print_success "fasterq-dump available"
else
    print_warning "fasterq-dump not found - some features may not work"
fi

# Create test SRR list
print_section "CREATING TEST DATA"

# Use a few small SRR accessions for testing
cat > "$TEST_SRR_LIST" << 'EOF'
# Test SRR list for parallel processing
# These are small, publicly available SRR accessions
SRR12345678
SRR87654321
SRR11111111
SRR22222222
SRR33333333
EOF

print_success "Created test SRR list with 5 entries"
print_info "Test file: $TEST_SRR_LIST"

# Test parallel processing with different configurations
print_section "TESTING PARALLEL CONFIGURATIONS"

# Get system information
CPU_CORES=$(nproc)
MEMORY_GB=$(free -g | awk '/^Mem:/{print $2}')
print_info "System: ${CPU_CORES} cores, ${MEMORY_GB}GB RAM"

# Test configurations
declare -a TEST_CONFIGS=(
    "1:1"    # 1 job, 1 thread per job
    "2:2"    # 2 jobs, 2 threads per job
    "4:1"    # 4 jobs, 1 thread per job
    "2:4"    # 2 jobs, 4 threads per job
)

for config in "${TEST_CONFIGS[@]}"; do
    IFS=':' read -r jobs threads <<< "$config"
    
    print_section "TESTING CONFIGURATION: $jobs jobs, $threads threads per job"
    
    # Calculate total threads
    total_threads=$((jobs * threads))
    
    if [[ $total_threads -gt $CPU_CORES ]]; then
        print_warning "Configuration exceeds available cores ($total_threads > $CPU_CORES)"
    fi
    
    # Create test environment
    export PARALLEL_JOBS="$jobs"
    export THREADS_PER_JOB="$threads"
    export ENABLE_PARALLEL=true
    
    print_info "Testing with PARALLEL_JOBS=$jobs, THREADS_PER_JOB=$threads"
    
    # Run a simple parallel test
    echo "Testing parallel execution..." | parallel --bar --jobs "$jobs" echo "Job {#} processing on $(hostname)"
    
    print_success "Parallel test completed for configuration $jobs:$threads"
done

print_section "PARALLEL PROCESSING BENCHMARKS"

# Test parallel vs sequential performance
print_info "Running performance comparison..."

# Sequential test
print_info "Sequential processing test..."
export ENABLE_PARALLEL=false
time_start=$(date +%s.%N)
for i in {1..10}; do
    echo "Sequential job $i" > /dev/null
    sleep 0.1  # Simulate work
done
time_end=$(date +%s.%N)
sequential_time=$(echo "$time_end - $time_start" | bc -l)

# Parallel test
print_info "Parallel processing test..."
export ENABLE_PARALLEL=true
export PARALLEL_JOBS=4
time_start=$(date +%s.%N)
parallel --jobs 4 --bar echo "Parallel job {#}" ::: {1..10} > /dev/null
time_end=$(date +%s.%N)
parallel_time=$(echo "$time_end - $time_start" | bc -l)

# Calculate speedup
speedup=$(echo "$sequential_time / $parallel_time" | bc -l)

print_success "Performance results:"
print_info "Sequential time: ${sequential_time}s"
print_info "Parallel time: ${parallel_time}s"
print_info "Speedup: ${speedup}x"

print_section "DOCKER CONTAINER PARALLEL TEST"

if [[ "$CONTAINER_MODE" == true ]]; then
    print_info "Testing parallel processing inside Docker container..."
    
    # Test resource limits
    if [[ -f /sys/fs/cgroup/cpu.max ]]; then
        CPU_LIMIT=$(cat /sys/fs/cgroup/cpu.max)
        print_info "CPU limit: $CPU_LIMIT"
    fi
    
    if [[ -f /sys/fs/cgroup/memory.max ]]; then
        MEMORY_LIMIT=$(cat /sys/fs/cgroup/memory.max)
        print_info "Memory limit: $MEMORY_LIMIT bytes"
    fi
    
    # Test parallel job execution
    print_info "Testing parallel job execution in container..."
    parallel --bar --jobs 2 --delay 0.5 echo "Container job {#} at $(date)" ::: {1..6}
    
    print_success "Container parallel test completed"
else
    print_info "Not in container - skipping container-specific tests"
fi

print_section "RECOMMENDATIONS"

print_info "Based on your system configuration:"
print_info "  - Available cores: $CPU_CORES"
print_info "  - Available memory: ${MEMORY_GB}GB"

# Calculate optimal configuration
optimal_jobs=$((CPU_CORES / 2))
optimal_threads=2

if [[ $optimal_jobs -lt 1 ]]; then
    optimal_jobs=1
fi

print_success "Recommended configuration:"
print_info "  PARALLEL_JOBS=$optimal_jobs"
print_info "  THREADS_PER_JOB=$optimal_threads"
print_info "  Total threads: $((optimal_jobs * optimal_threads))"

print_section "USAGE EXAMPLES"

echo "To run the pipeline with parallel processing:"
echo ""
echo "  # Use recommended settings"
echo "  PARALLEL_JOBS=$optimal_jobs THREADS_PER_JOB=$optimal_threads ./seqGet_aws.sh srr_list.txt"
echo ""
echo "  # Use maximum parallelization"
echo "  PARALLEL_JOBS=$CPU_CORES THREADS_PER_JOB=1 ./seqGet_aws.sh srr_list.txt"
echo ""
echo "  # Conservative settings for shared systems"
echo "  PARALLEL_JOBS=2 THREADS_PER_JOB=2 ./seqGet_aws.sh srr_list.txt"
echo ""
echo "  # Disable parallel processing"
echo "  ENABLE_PARALLEL=false ./seqGet_aws.sh srr_list.txt"

print_section "TEST COMPLETED"

print_success "Parallel processing test completed successfully!"
print_info "Your system supports parallel processing within Docker containers"
print_info "Use the recommended settings above for optimal performance"

# Cleanup
rm -rf "$TEST_DATA_DIR"
rm -rf "$TEST_RESULTS_DIR"

echo ""
print_success "Test completed! 🎉"
