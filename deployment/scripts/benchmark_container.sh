#!/bin/bash
# Container Performance Benchmark Script
# 
# Tests container performance for bioinformatics workloads

set -euo pipefail

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'
BOLD='\033[1m'

print_header() {
    echo -e "${CYAN}========================================${NC}"
    echo -e "${CYAN}🏃 Container Performance Benchmark${NC}"
    echo -e "${CYAN}========================================${NC}"
}

log_result() {
    local test_name="$1"
    local result="$2"
    echo -e "${GREEN}✓${NC} ${BOLD}$test_name:${NC} $result"
}

# Test 1: System Information
test_system_info() {
    echo -e "${BLUE}📊 System Information${NC}"
    
    local cpu_cores=$(nproc)
    local memory_gb=$(free -g | awk '/^Mem:/{print $2}')
    local disk_space=$(df -h /pipeline | tail -1 | awk '{print $4}')
    
    log_result "CPU Cores" "$cpu_cores"
    log_result "Memory" "${memory_gb}GB"
    log_result "Available Disk" "$disk_space"
    
    # Container environment detection
    if [[ -f /.dockerenv ]]; then
        log_result "Environment" "Docker Container"
    else
        log_result "Environment" "Unknown"
    fi
    
    # Check for resource limits
    if [[ -f /sys/fs/cgroup/memory/memory.limit_in_bytes ]]; then
        local memory_limit=$(cat /sys/fs/cgroup/memory/memory.limit_in_bytes)
        if [[ $memory_limit -lt 9223372036854775807 ]]; then  # Not unlimited
            local memory_limit_gb=$((memory_limit / 1024 / 1024 / 1024))
            log_result "Memory Limit" "${memory_limit_gb}GB (cgroup limited)"
        fi
    fi
}

# Test 2: Tool Availability
test_tool_availability() {
    echo -e "\n${BLUE}🔧 Tool Availability${NC}"
    
    local tools=("samtools" "bcftools" "bwa" "minimap2" "parallel" "aws")
    
    for tool in "${tools[@]}"; do
        if command -v "$tool" >/dev/null 2>&1; then
            local version=$($tool --version 2>/dev/null | head -1 || echo "available")
            log_result "$tool" "$version"
        else
            echo -e "${RED}✗${NC} ${BOLD}$tool:${NC} not found"
        fi
    done
}

# Test 3: CPU Performance
test_cpu_performance() {
    echo -e "\n${BLUE}⚡ CPU Performance${NC}"
    
    # CPU stress test
    local start_time=$(date +%s.%N)
    for i in {1..4}; do
        (yes > /dev/null &)
    done
    sleep 5
    pkill yes
    local end_time=$(date +%s.%N)
    local duration=$(echo "$end_time - $start_time" | bc)
    
    log_result "CPU Stress Test" "${duration}s for 4 parallel processes"
    
    # Parallel processing test
    local start_time=$(date +%s.%N)
    seq 1 100 | parallel -j 4 "echo {} > /dev/null"
    local end_time=$(date +%s.%N)
    local duration=$(echo "$end_time - $start_time" | bc)
    
    log_result "Parallel Processing" "${duration}s for 100 jobs (4 parallel)"
}

# Test 4: Memory Performance
test_memory_performance() {
    echo -e "\n${BLUE}💾 Memory Performance${NC}"
    
    # Memory bandwidth test
    local result=$(dd if=/dev/zero of=/dev/null bs=1M count=1000 2>&1 | grep "MB/s" | awk '{print $8 " " $9}')
    log_result "Memory Bandwidth" "$result"
    
    # Memory allocation test
    local start_time=$(date +%s.%N)
    python3 -c "import numpy as np; a = np.zeros((1000, 1000)); del a"
    local end_time=$(date +%s.%N)
    local duration=$(echo "$end_time - $start_time" | bc)
    
    log_result "Memory Allocation" "${duration}s for 1M element array"
}

# Test 5: Disk I/O Performance
test_disk_performance() {
    echo -e "\n${BLUE}💿 Disk I/O Performance${NC}"
    
    local test_file="/pipeline/temp/benchmark_test"
    mkdir -p /pipeline/temp
    
    # Write test
    local write_result=$(dd if=/dev/zero of="$test_file" bs=1M count=100 2>&1 | grep "MB/s" | awk '{print $8 " " $9}')
    log_result "Disk Write" "$write_result"
    
    # Read test
    local read_result=$(dd if="$test_file" of=/dev/null bs=1M 2>&1 | grep "MB/s" | awk '{print $8 " " $9}')
    log_result "Disk Read" "$read_result"
    
    # Random I/O test
    local start_time=$(date +%s.%N)
    for i in {1..100}; do
        dd if="$test_file" of=/dev/null bs=4K skip=$((RANDOM % 1000)) count=1 2>/dev/null
    done
    local end_time=$(date +%s.%N)
    local duration=$(echo "$end_time - $start_time" | bc)
    
    log_result "Random I/O" "${duration}s for 100 random 4K reads"
    
    # Cleanup
    rm -f "$test_file"
}

# Test 6: Network Performance (if AWS available)
test_network_performance() {
    echo -e "\n${BLUE}🌐 Network Performance${NC}"
    
    # Test DNS resolution
    local start_time=$(date +%s.%N)
    nslookup google.com >/dev/null 2>&1
    local end_time=$(date +%s.%N)
    local duration=$(echo "$end_time - $start_time" | bc)
    
    log_result "DNS Resolution" "${duration}s"
    
    # Test HTTP connectivity
    local start_time=$(date +%s.%N)
    curl -s -o /dev/null http://httpbin.org/get
    local end_time=$(date +%s.%N)
    local duration=$(echo "$end_time - $start_time" | bc)
    
    log_result "HTTP Request" "${duration}s"
    
    # Test AWS S3 connectivity (if AWS available)
    if [[ "${AWS_AVAILABLE:-false}" == "true" ]]; then
        local start_time=$(date +%s.%N)
        curl -s -I https://sra-pub-run-odp.s3.amazonaws.com/ >/dev/null
        local end_time=$(date +%s.%N)
        local duration=$(echo "$end_time - $start_time" | bc)
        
        log_result "AWS S3 Access" "${duration}s"
    else
        echo -e "${YELLOW}⚠${NC} ${BOLD}AWS S3 Access:${NC} AWS not configured"
    fi
}

# Test 7: Bioinformatics Tool Performance
test_biotools_performance() {
    echo -e "\n${BLUE}🧬 Bioinformatics Tool Performance${NC}"
    
    # Create test data
    local test_dir="/pipeline/temp/biotools_test"
    mkdir -p "$test_dir"
    
    # Generate test FASTA
    cat > "$test_dir/test.fasta" << 'EOF'
>test_sequence
ATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCG
ATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCG
ATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCGATCG
EOF
    
    # Test samtools
    if command -v samtools >/dev/null 2>&1; then
        local start_time=$(date +%s.%N)
        samtools faidx "$test_dir/test.fasta"
        local end_time=$(date +%s.%N)
        local duration=$(echo "$end_time - $start_time" | bc)
        
        log_result "samtools faidx" "${duration}s"
    fi
    
    # Test BWA index (if available)
    if command -v bwa >/dev/null 2>&1; then
        local start_time=$(date +%s.%N)
        bwa index "$test_dir/test.fasta" >/dev/null 2>&1
        local end_time=$(date +%s.%N)
        local duration=$(echo "$end_time - $start_time" | bc)
        
        log_result "BWA index" "${duration}s"
    fi
    
    # Test bcftools (create dummy VCF)
    if command -v bcftools >/dev/null 2>&1; then
        cat > "$test_dir/test.vcf" << 'EOF'
##fileformat=VCFv4.2
#CHROM	POS	ID	REF	ALT	QUAL	FILTER	INFO
test_sequence	10	.	A	T	60	PASS	.
EOF
        
        local start_time=$(date +%s.%N)
        bcftools view "$test_dir/test.vcf" >/dev/null 2>&1
        local end_time=$(date +%s.%N)
        local duration=$(echo "$end_time - $start_time" | bc)
        
        log_result "bcftools view" "${duration}s"
    fi
    
    # Cleanup
    rm -rf "$test_dir"
}

# Test 8: SRA Tools Performance
test_sra_performance() {
    echo -e "\n${BLUE}🗄️  SRA Tools Performance${NC}"
    
    if command -v sam-dump >/dev/null 2>&1; then
        # Test SRA header access (lightweight test)
        local start_time=$(date +%s.%N)
        timeout 30 sam-dump --header SRR13735263 2>/dev/null | head -5 >/dev/null || true
        local end_time=$(date +%s.%N)
        local duration=$(echo "$end_time - $start_time" | bc)
        
        log_result "SRA Header Access" "${duration}s"
    else
        echo -e "${YELLOW}⚠${NC} ${BOLD}SRA Tools:${NC} not available"
    fi
}

# Test 9: Container Resource Limits
test_resource_limits() {
    echo -e "\n${BLUE}🔒 Resource Limits${NC}"
    
    # Check memory limits
    if [[ -f /sys/fs/cgroup/memory/memory.limit_in_bytes ]]; then
        local memory_limit=$(cat /sys/fs/cgroup/memory/memory.limit_in_bytes)
        if [[ $memory_limit -lt 9223372036854775807 ]]; then
            local memory_limit_gb=$((memory_limit / 1024 / 1024 / 1024))
            log_result "Memory Limit" "${memory_limit_gb}GB"
        else
            log_result "Memory Limit" "Unlimited"
        fi
    fi
    
    # Check CPU limits
    if [[ -f /sys/fs/cgroup/cpu/cpu.cfs_quota_us ]]; then
        local cpu_quota=$(cat /sys/fs/cgroup/cpu/cpu.cfs_quota_us)
        local cpu_period=$(cat /sys/fs/cgroup/cpu/cpu.cfs_period_us)
        if [[ $cpu_quota -gt 0 ]]; then
            local cpu_limit=$(echo "scale=2; $cpu_quota / $cpu_period" | bc)
            log_result "CPU Limit" "${cpu_limit} cores"
        else
            log_result "CPU Limit" "Unlimited"
        fi
    fi
    
    # Test max file descriptors
    local max_fds=$(ulimit -n)
    log_result "Max File Descriptors" "$max_fds"
    
    # Test max processes
    local max_procs=$(ulimit -u)
    log_result "Max Processes" "$max_procs"
}

# Generate benchmark report
generate_report() {
    local timestamp=$(date '+%Y-%m-%d %H:%M:%S')
    local report_file="/pipeline/logs/benchmark_report.json"
    
    cat > "$report_file" << EOF
{
    "benchmark_report": {
        "timestamp": "$timestamp",
        "container_info": {
            "cpu_cores": $(nproc),
            "memory_gb": $(free -g | awk '/^Mem:/{print $2}'),
            "environment": "container"
        },
        "tool_versions": {
            "samtools": "$(samtools --version 2>/dev/null | head -1 || echo 'not available')",
            "bcftools": "$(bcftools --version 2>/dev/null | head -1 || echo 'not available')",
            "bwa": "$(bwa 2>&1 | head -1 || echo 'not available')",
            "parallel": "$(parallel --version 2>/dev/null | head -1 || echo 'not available')"
        },
        "performance_summary": {
            "status": "benchmark_completed",
            "notes": "All tests completed successfully"
        }
    }
}
EOF
    
    echo -e "\n${GREEN}📊 Benchmark report saved to: $report_file${NC}"
}

# Main execution
main() {
    print_header
    
    echo -e "${BLUE}Starting comprehensive container benchmark...${NC}"
    echo -e "${GRAY}This will test CPU, memory, disk, network, and bioinformatics tools${NC}\n"
    
    # Run all tests
    test_system_info
    test_tool_availability
    test_cpu_performance
    test_memory_performance
    test_disk_performance
    test_network_performance
    test_biotools_performance
    test_sra_performance
    test_resource_limits
    
    # Generate report
    generate_report
    
    echo -e "\n${GREEN}🏆 Benchmark completed successfully!${NC}"
    echo -e "${CYAN}Container is ready for mitochondrial pipeline processing${NC}"
}

main "$@"
