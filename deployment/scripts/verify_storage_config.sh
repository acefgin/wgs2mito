#!/usr/bin/env bash
# Storage Configuration Verification Script for AWS Pipeline
# This script verifies that temporary file operations use the mounted large storage

set -euo pipefail

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

print_header() {
    echo -e "${BLUE}============================================================${NC}"
    echo -e "${BLUE}  🔍 Storage Configuration Verification${NC}"
    echo -e "${BLUE}============================================================${NC}"
}

print_section() {
    echo -e "\n${BLUE}--------------------------------------------------${NC}"
    echo -e "${BLUE}$1${NC}"
    echo -e "${BLUE}--------------------------------------------------${NC}"
}

print_success() {
    echo -e "  ${GREEN}✓${NC} $1"
}

print_warning() {
    echo -e "  ${YELLOW}⚠${NC} $1"
}

print_error() {
    echo -e "  ${RED}✗${NC} $1"
}

print_info() {
    echo -e "  ${BLUE}ℹ${NC} $1"
}

# Check mounted storage
check_mounted_storage() {
    print_section "MOUNTED STORAGE CHECK"
    
    if [[ -d "/mnt/data1" ]]; then
        print_success "Large storage mount found at /mnt/data1"
        
        # Check if it's actually mounted
        if mountpoint -q /mnt/data1 2>/dev/null; then
            print_success "/mnt/data1 is properly mounted"
            
            # Get filesystem info
            local fs_info=$(df -h /mnt/data1 | tail -1)
            local available=$(echo "$fs_info" | awk '{print $4}')
            print_info "Available space: $available"
            
            # Test write permissions
            if touch /mnt/data1/test_write 2>/dev/null; then
                rm -f /mnt/data1/test_write
                print_success "Write permissions confirmed"
            else
                print_error "No write permissions on /mnt/data1"
                return 1
            fi
        else
            print_warning "/mnt/data1 exists but is not mounted"
            return 1
        fi
    else
        print_error "Large storage mount not found at /mnt/data1"
        return 1
    fi
}

# Check environment variables
check_environment_vars() {
    print_section "ENVIRONMENT VARIABLES"
    
    # Check TMPDIR configuration
    if [[ "${TMPDIR:-}" == "/mnt/data1/tmp" ]]; then
        print_success "TMPDIR correctly set to /mnt/data1/tmp"
    else
        print_warning "TMPDIR not set to large storage: ${TMPDIR:-unset}"
    fi
    
    # Check other temp variables
    if [[ "${TMP:-}" == "/mnt/data1/tmp" ]]; then
        print_success "TMP correctly set to /mnt/data1/tmp"
    else
        print_warning "TMP not set to large storage: ${TMP:-unset}"
    fi
    
    if [[ "${TEMP:-}" == "/mnt/data1/tmp" ]]; then
        print_success "TEMP correctly set to /mnt/data1/tmp"
    else
        print_warning "TEMP not set to large storage: ${TEMP:-unset}"
    fi
    
    # Check SRA configuration
    if [[ "${SRA_DISABLE_CACHE:-}" == "1" ]]; then
        print_success "SRA cache disabled"
    else
        print_warning "SRA cache not disabled"
    fi
}

# Check temporary directories
check_temp_directories() {
    print_section "TEMPORARY DIRECTORIES"
    
    local temp_dir="${TMPDIR:-/tmp}"
    
    if [[ -d "$temp_dir" ]]; then
        print_success "Temporary directory exists: $temp_dir"
        
        # Test write access
        if touch "$temp_dir/test_temp_write" 2>/dev/null; then
            rm -f "$temp_dir/test_temp_write"
            print_success "Temporary directory is writable"
        else
            print_error "Cannot write to temporary directory: $temp_dir"
        fi
        
        # Check available space
        local temp_space=$(df -h "$temp_dir" | tail -1 | awk '{print $4}')
        print_info "Available space in temp directory: $temp_space"
    else
        print_error "Temporary directory does not exist: $temp_dir"
    fi
}

# Check SRA cache configuration
check_sra_cache() {
    print_section "SRA CACHE CONFIGURATION"
    
    if command -v vdb-config >/dev/null 2>&1; then
        print_success "vdb-config found"
        
        # Get current cache setting
        local cache_root
        if cache_root=$(vdb-config --get /repository/user/main/public/root 2>/dev/null); then
            print_info "SRA cache root: $cache_root"
            
            if [[ "$cache_root" == *"/mnt/data1/"* ]]; then
                print_success "SRA cache configured to use large storage"
            else
                print_warning "SRA cache not using large storage"
            fi
        else
            print_info "Could not retrieve SRA cache configuration"
        fi
    else
        print_warning "vdb-config not found"
    fi
}

# Check samtools configuration
check_samtools_config() {
    print_section "SAMTOOLS CONFIGURATION"
    
    if command -v samtools >/dev/null 2>&1; then
        print_success "samtools found"
        
        # Test temporary file creation
        local test_temp_dir="${TMPDIR:-/tmp}/samtools_test_$$"
        mkdir -p "$test_temp_dir"
        
        if [[ -d "$test_temp_dir" ]]; then
            print_success "Samtools temporary directory created: $test_temp_dir"
            rmdir "$test_temp_dir"
        else
            print_error "Failed to create samtools temporary directory"
        fi
    else
        print_error "samtools not found"
    fi
}

# Check disk space on both filesystems
check_disk_space() {
    print_section "DISK SPACE ANALYSIS"
    
    print_info "Root filesystem (/dev/root):"
    df -h / | tail -1 | awk '{printf "  Size: %s  Used: %s  Available: %s  Use%%: %s\n", $2, $3, $4, $5}'
    
    if [[ -d "/mnt/data1" ]]; then
        print_info "Large storage (/mnt/data1):"
        df -h /mnt/data1 | tail -1 | awk '{printf "  Size: %s  Used: %s  Available: %s  Use%%: %s\n", $2, $3, $4, $5}'
        
        # Calculate available space in GB for comparison
        local root_avail_kb=$(df /dev/root | tail -1 | awk '{print $4}')
        local data_avail_kb=$(df /mnt/data1 | tail -1 | awk '{print $4}')
        local root_avail_gb=$((root_avail_kb / 1024 / 1024))
        local data_avail_gb=$((data_avail_kb / 1024 / 1024))
        
        print_info "Root available: ${root_avail_gb}GB, Large storage available: ${data_avail_gb}GB"
        
        if [[ $data_avail_gb -gt $root_avail_gb ]]; then
            print_success "Large storage has more available space than root"
        else
            print_warning "Large storage doesn't have significantly more space than root"
        fi
    fi
}

# Test storage performance
test_storage_performance() {
    print_section "STORAGE PERFORMANCE TEST"
    
    print_info "Testing write performance to different locations..."
    
    # Test root filesystem
    local root_speed
    if root_speed=$(timeout 10 bash -c "dd if=/dev/zero of=/tmp/perf_test bs=1M count=100 2>&1" | grep -o '[0-9.]* MB/s' | tail -1 2>/dev/null); then
        print_info "Root filesystem write speed: $root_speed"
        rm -f /tmp/perf_test
    else
        print_warning "Could not test root filesystem performance"
    fi
    
    # Test large storage if available
    if [[ -d "/mnt/data1" ]]; then
        local data_speed
        if data_speed=$(timeout 10 bash -c "dd if=/dev/zero of=/mnt/data1/perf_test bs=1M count=100 2>&1" | grep -o '[0-9.]* MB/s' | tail -1 2>/dev/null); then
            print_info "Large storage write speed: $data_speed"
            rm -f /mnt/data1/perf_test
        else
            print_warning "Could not test large storage performance"
        fi
    fi
}

# Generate configuration recommendations
generate_recommendations() {
    print_section "CONFIGURATION RECOMMENDATIONS"
    
    if [[ ! -d "/mnt/data1" ]]; then
        print_warning "Recommendation: Mount additional storage at /mnt/data1"
        echo "    sudo mkdir -p /mnt/data1"
        echo "    sudo mount /dev/xvdb /mnt/data1"
        echo "    sudo chmod 777 /mnt/data1"
    fi
    
    if [[ "${TMPDIR:-}" != "/mnt/data1/tmp" ]]; then
        print_warning "Recommendation: Set environment variables before running pipeline:"
        echo "    export TMPDIR=/mnt/data1/tmp"
        echo "    export TMP=/mnt/data1/tmp"
        echo "    export TEMP=/mnt/data1/tmp"
    fi
    
    if [[ "${SRA_DISABLE_CACHE:-}" != "1" ]]; then
        print_warning "Recommendation: Disable SRA caching:"
        echo "    export SRA_DISABLE_CACHE=1"
        echo "    export VDB_CONFIG_NO_USER_SETTINGS=1"
        echo "    export NCBI_SETTINGS=\"\""
    fi
}

# Main execution
main() {
    print_header
    
    local exit_code=0
    
    check_mounted_storage || exit_code=1
    check_environment_vars
    check_temp_directories
    check_sra_cache
    check_samtools_config
    check_disk_space
    test_storage_performance
    generate_recommendations
    
    print_section "VERIFICATION SUMMARY"
    
    if [[ $exit_code -eq 0 ]]; then
        print_success "Storage configuration verification completed successfully"
    else
        print_warning "Storage configuration has issues that should be addressed"
    fi
    
    return $exit_code
}

# Run the verification
main "$@"
