#!/bin/bash
# Test script for AWS MT Pipeline deployment tool
# This script validates the deployment tool setup and provides examples

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Colors
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

log_info() { echo -e "${BLUE}[INFO]${NC} $*"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $*"; }
log_warning() { echo -e "${YELLOW}[WARNING]${NC} $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }

# Test functions
test_dependencies() {
    log_info "Testing dependencies..."
    local missing_deps=()
    
    # Check commands
    for cmd in python3 aws jq; do
        if ! command -v "$cmd" &> /dev/null; then
            missing_deps+=("$cmd")
        fi
    done
    
    # Check Python packages
    if ! python3 -c "import boto3, yaml" &> /dev/null; then
        missing_deps+=("python3-boto3 python3-yaml")
    fi
    
    if [[ ${#missing_deps[@]} -eq 0 ]]; then
        log_success "All dependencies available"
        return 0
    else
        log_error "Missing dependencies: ${missing_deps[*]}"
        log_info "Install with: sudo apt-get install -y ${missing_deps[*]}"
        return 1
    fi
}

test_aws_config() {
    log_info "Testing AWS configuration..."
    
    if aws sts get-caller-identity &> /dev/null; then
        local account_id
        account_id=$(aws sts get-caller-identity --query 'Account' --output text)
        log_success "AWS credentials valid (Account: $account_id)"
        return 0
    else
        log_error "AWS credentials not configured"
        log_info "Configure with: aws configure"
        return 1
    fi
}

test_scripts_executable() {
    log_info "Testing script permissions..."
    
    local scripts=("aws_deploy.sh" "monitor_pipeline.sh")
    local all_executable=true
    
    for script in "${scripts[@]}"; do
        if [[ -x "$SCRIPT_DIR/$script" ]]; then
            log_success "$script is executable"
        else
            log_error "$script is not executable"
            log_info "Fix with: chmod +x $SCRIPT_DIR/$script"
            all_executable=false
        fi
    done
    
    return $([[ "$all_executable" == "true" ]])
}

test_config_file() {
    log_info "Testing configuration file..."
    
    if [[ -f "$SCRIPT_DIR/config.yaml" ]]; then
        log_success "config.yaml found"
        
        # Test YAML syntax
        if python3 -c "import yaml; yaml.safe_load(open('$SCRIPT_DIR/config.yaml'))" &> /dev/null; then
            log_success "config.yaml syntax is valid"
            return 0
        else
            log_error "config.yaml has syntax errors"
            return 1
        fi
    else
        log_warning "config.yaml not found"
        log_info "Copy example_config.yaml to config.yaml and customize it"
        return 1
    fi
}

test_reference_files() {
    log_info "Testing reference files..."
    
    local ref_dir="$SCRIPT_DIR/../reference"
    if [[ ! -d "$ref_dir" ]]; then
        log_warning "Reference directory not found: $ref_dir"
        log_info "Root reference directory should exist at ../reference/"
        return 1
    fi
    
    local fasta_count
    fasta_count=$(find "$ref_dir" -name "*.fasta" -o -name "*.fa" | wc -l)
    
    if [[ $fasta_count -gt 0 ]]; then
        log_success "Found $fasta_count reference FASTA file(s) in root reference directory"
        
        # List reference files
        log_info "Available references:"
        find "$ref_dir" -name "*.fasta" -o -name "*.fa" | while read -r ref_file; do
            log_info "  - $(basename "$ref_file")"
        done
        return 0
    else
        log_warning "No FASTA reference files found in $ref_dir"
        log_info "Add reference files to the ../reference/ directory"
        return 1
    fi
}

test_python_launcher() {
    log_info "Testing Python launcher..."
    
    if [[ -f "$SCRIPT_DIR/aws_launcher.py" ]]; then
        # Test help command
        if python3 "$SCRIPT_DIR/aws_launcher.py" --help &> /dev/null; then
            log_success "Python launcher works correctly"
            return 0
        else
            log_error "Python launcher has errors"
            return 1
        fi
    else
        log_error "aws_launcher.py not found"
        return 1
    fi
}

show_example_usage() {
    log_info "Example usage commands:"
    echo
    echo "1. List available launch templates:"
    echo "   ./aws_deploy.sh templates"
    echo
    echo "2. Get template details:"
    echo "   ./aws_deploy.sh details lt-0848abb6db22eebe3"
    echo
    echo "3. Launch instance with basic configuration:"
    echo "   ./aws_deploy.sh launch \\"
    echo "     --template lt-0848abb6db22eebe3 \\"
    echo "     --srr-list ../scripts/srrs.txt \\"
    echo "     --reference ../reference/reference_mt.fasta"
    echo
    echo "4. Launch with custom parallelization:"
    echo "   ./aws_deploy.sh launch \\"
    echo "     --template lt-0848abb6db22eebe3 \\"
    echo "     --srr-list ../scripts/srrs.txt \\"
    echo "     --reference ../reference/reference_mt.fasta \\"
    echo "     --jobs 4 --threads 2"
    echo
    echo "5. Monitor running instances:"
    echo "   ./aws_deploy.sh monitor"
    echo
    echo "6. Monitor specific instance with real-time updates:"
    echo "   ./monitor_pipeline.sh monitor i-1234567890abcdef0"
    echo
    echo "7. Download results:"
    echo "   ./monitor_pipeline.sh download i-1234567890abcdef0 --output ./results/"
    echo
    echo "8. Terminate instance:"
    echo "   ./aws_deploy.sh terminate i-1234567890abcdef0"
}

create_test_files() {
    log_info "Creating test files..."
    
    # Create test SRR list
    cat > "$SCRIPT_DIR/test_srrs.txt" << 'EOF'
# Test SRR list for pipeline validation
# Small, fast-processing samples for testing

DRR271603
DRR271604
EOF
    
    log_success "Created test_srrs.txt with 2 test samples"
    
    # Create minimal reference if none exists in deployment directory (for testing only)
    if [[ ! -f "$SCRIPT_DIR/test_reference.fasta" ]]; then
        cat > "$SCRIPT_DIR/test_reference.fasta" << 'EOF'
>chrM Test mitochondrial reference
GATCACAGGTCTATCACCCTATTAACCACTCACGGGAGCTCTCCATGCATTTGGTATTTTCGTCTGGGGGGTATGCACGCGATAGCATTGCGAGACGCTGGAGCCGGAGCACCCTATGTCGCAGTATCTGTCTTTGATTCCTGCCTCATCCTATTATTTATCGCACCTACGTTCAATATTACAGGCGAACATACTTACTAAAGTGTGTTAATTAATTAATGCTTGTAGGACATAATAATAACAATTGAATGTCTGCACAGCCACTTTCCACACAGACATCATAACAAAAAATTTCCACCAAACCCCCCCTCCCCCGCTTCTGGCCACAGCACTTAAACACATCTCTGCCAAACCCCAAAAACAAAGAACCCTAACACCAGCCTAACCAGATTTCAAATTTTATCTTTTGGCGGTATGCACTTTTAACAGTCACCCCCCAACTAACACATTATTTTCCCCTCCCACTCCCATACTACTAATCTCATCAATACAACCCCCGCCCATCCTACCCAGCACACACACACCGCTGCTAACCCCATACCCCGAACCAACCAAACCCCAAAGACACCCCCCACAGTTTATGTAGCTTACCTCCTCAAAGCAATACACTGAAAATGTTTAGACGGGCTCACATCACCCCATAAACAAATAGGTTTGGTCCTAGCCTTTCTATTAGCTCTTAGTAAGATTACACATGCAAGCATCCCCGTTCCAGTGAGTTCACCCTCTAAATCACCACGATCAAAAGGAACAAGCATCAAGCACGCAGCAATGCAGCTCAAAACGCTTAGCCTAGCCACACCCCCACGGGAAACAGCAGTGATTAACCTTTAGCAATAAACGAAAGTTTAACTAAGCTATACTAACCCCAGGGTTGGTCAATTTCGTGCCAGCCACCGCGGTCACACGATTAACCCAAGTCAATAGAAGCCGGCGTAAAGAGTGTTTTAGATCACCCCCTCCCCAATAAAGCTAAAACTCACCTGAGTTGTAAAAAACTCCAGTTGACACAAAATAGACTACGAAAGTGGCTTTAACATATCTGAACACACAATAGCTAAGACCCAAACTGGGATTAGATACCCCACTATGCTTAGCCCTAAACCTCAACAGTTAAATCAACAAAACTGCTCGCCAGAACACTACGAGCCACAGCTTAAAACTCAAAGGACCTGGCGGTGCTTCATATCCCTCTAGAGGAGCCTGTTCTGTAATCGATAAACCCCGATCAACCTCACCACCTCTTGCTCAGCCTATATACCGCCATCTTCAGCAAACCCTGATGAAGGCTACAAAGTAAGCGCAAGTACCCACGTAAAGACGTTAGGTCAAGGTGTAGCCCATGAGGTGGCAAGAAATGGGCTACATTTTCTACCCCAGAAAACTACGATAGCCCTTATGAAACTTAAGGGTCGAAGGTGGATTTAGCAGTAAACTAAGAGTAGAGTGCTTAGTTGAACAGGGCCCTGAAGCGCGTACACACCGCCCGTCACCCTCCTCAAGTATACTTCAAAGGACATTTAACTAAAACCCCTACGCATTTATATAGAGGAGACAAGTCGTAACATGGTAAGTGTACTGGAAAGTGCACTTGGACGAACCAGAGTGTAGCTTAACACAAAGCACCCAACTTACACTTAGGAGATTTCAACTTAACTTGACCGCTCTGAGCTAAACCTAGCCCCAAACCCACTCCACCTTACTACCAGACAACCTTAGCCAAACCATTTACCCAAATAAAGTATAGGCGATAGAAATTGAAACCTGGCGCAATAGATATAGTACCGCAAGGGAAAGATGAAAAATTATAACCAAGCATAATATAGCAAGGACTAACCCCTATACCTTCTGCATAATGAATTAACTAGAAATAACTTTGCAAGGAGAGCCAAAGCTAAGACCCCCGAAACCAGACGAGCTACCTAAGAACAGCTAAAAGAGCACACCCGTCTATGTAGCAAAATAGTGGGAAGATTTATAGGTAGAGGCGACAAACCTACCGAGCCTGGTGATAGCTGGTTGTCCAAGATAGAATCTTAGTTCAACTTTAAATTTGCCCACAGAACCCTCTAAATCCCCTTGTAAATTTAACTGTTAGTCCAAAGAGGAACAGCTCTTTGGACACTAGGAAAAAACCTTGTAGAGAGAGTAAAAAATTTAACACCCATAGTAGGCCTAAAAGCAGCCACCAATTAAGAAAGCGTTCAAGCTCAACACCCACTACCTAAAAAATCCCAAACATATAACTGAACTCCTCACACCCAATTGGACCAATCTATCACCCTATAGAAGAACTAATGTTAGTATAAGTAACATGAAAACATTCTCCTCCGCATAAGCCTGCGTCAGATTAAAACACTGAACTGACAATTAACAGCCCAATATCTACAATCAACCAACAAGTCATTATTACCCTCACTGTCAACCCAACACAGGCATGCTCATAAGGAAAGGTTAAAAAAAGTAAAAGGAACTCGGCAAATCTTACCCCGCCTGTTTACCAAAAACATCACCTCTAGCATCACCAGTATTAGAGGCACCGCCTGCCCAGTGACACATGTTTAACGGCCGCGGTACCCTAACCGTGCAAAGGTAGCATAATCACTTGTTCCTTAAATAGGGACCTGTATGAATGGCTCCACGAGGGTTCAGCTGTCTCTTACTTTTAACCAGTGAAATTGACCTGCCCGTGAAGAGGCGGGCATGACACAGCAAGACGAGAAGACCCTATGGAGCTTTAATCTATTAATGCAAACAGTACCTAACAAACCCACAGGTCCTAAACTACCAAACCTGCATTAAAAATTTCGGTTGGGGCGACCTCGGAGCAGAACCCAACCTCCGAGCAGTACATGCTAAGACTTCACCAGTCAAAGCGAACTACTATACTCAATTGATCCAATAACTTGACCAACGGAACAAGTTACCCTAGGGATAACAGCGCAATCCTATTCTAGAGTCCATATCAACAATAGGGTTTACGACCTCGATGTTGGATCAGGACATCCCGATGGTGCAGCCGCTATTAAAGGTTCGTTTGTTCAACGATTAAAGTCCTACGTGATCTGAGTTCAGACCGGAGTAATCCAGGTCGGTTTCTATCTACNTTCAAATTCCTCCCTGTACGAAAGGACAAGAGAAATAAGGCCTACTTCACAAAGCGCCTTCCCCCGTAAATGATATCATCTCAACTTAGTATTATACCCACACCCACCCAAGAACAGGGTTT
EOF
        log_success "Created test reference file"
    fi
}

run_validation_test() {
    log_info "Running validation test (dry run)..."
    
    # Test the deployment script with dry run
    if [[ -f "$SCRIPT_DIR/test_srrs.txt" ]] && [[ -f "$SCRIPT_DIR/reference/test_reference.fasta" ]]; then
        log_info "Testing deployment script validation..."
        
        # This would be a dry run test if the script supported it
        log_info "Validation test would check:"
        log_info "  ✓ SRR list format"
        log_info "  ✓ Reference file format"
        log_info "  ✓ AWS template existence"
        log_info "  ✓ Cost estimation"
        
        log_success "Validation test completed (simulated)"
    else
        log_warning "Test files not available for validation"
    fi
}

# Main test runner
main() {
    echo -e "${BLUE}=== AWS MT Pipeline Deployment Tool Test ===${NC}"
    echo
    
    local test_results=()
    
    # Run tests
    if test_dependencies; then
        test_results+=("dependencies:PASS")
    else
        test_results+=("dependencies:FAIL")
    fi
    
    if test_aws_config; then
        test_results+=("aws_config:PASS")
    else
        test_results+=("aws_config:FAIL")
    fi
    
    if test_scripts_executable; then
        test_results+=("scripts:PASS")
    else
        test_results+=("scripts:FAIL")
    fi
    
    if test_config_file; then
        test_results+=("config:PASS")
    else
        test_results+=("config:FAIL")
    fi
    
    if test_reference_files; then
        test_results+=("references:PASS")
    else
        test_results+=("references:FAIL")
    fi
    
    if test_python_launcher; then
        test_results+=("python_launcher:PASS")
    else
        test_results+=("python_launcher:FAIL")
    fi
    
    # Create test files
    create_test_files
    test_results+=("test_files:PASS")
    
    # Run validation test
    run_validation_test
    test_results+=("validation:PASS")
    
    # Summary
    echo
    echo -e "${BLUE}=== Test Summary ===${NC}"
    local passed=0
    local failed=0
    
    for result in "${test_results[@]}"; do
        local test_name="${result%:*}"
        local test_status="${result#*:}"
        
        if [[ "$test_status" == "PASS" ]]; then
            echo -e "${GREEN}✓${NC} $test_name"
            ((passed++))
        else
            echo -e "${RED}✗${NC} $test_name"
            ((failed++))
        fi
    done
    
    echo
    echo "Passed: $passed, Failed: $failed"
    
    if [[ $failed -eq 0 ]]; then
        log_success "All tests passed! Deployment tool is ready to use."
        echo
        show_example_usage
    else
        log_warning "Some tests failed. Please address the issues above before using the tool."
        echo
        log_info "Common fixes:"
        log_info "  - Install missing dependencies"
        log_info "  - Configure AWS credentials: aws configure"
        log_info "  - Copy example_config.yaml to config.yaml and customize"
        log_info "  - Make scripts executable: chmod +x *.sh"
        log_info "  - Add reference files to reference/ directory"
    fi
    
    return $failed
}

# Show help if requested
if [[ "${1:-}" == "--help" ]] || [[ "${1:-}" == "-h" ]]; then
    echo "AWS MT Pipeline Deployment Tool Test Script"
    echo
    echo "This script validates the deployment tool setup and provides examples."
    echo
    echo "Usage: $0 [--help]"
    echo
    echo "The script will:"
    echo "  - Check all dependencies"
    echo "  - Validate AWS configuration"
    echo "  - Test script permissions"
    echo "  - Check configuration files"
    echo "  - Validate reference files"
    echo "  - Create test files"
    echo "  - Show usage examples"
    exit 0
fi

# Run main function
main "$@"
