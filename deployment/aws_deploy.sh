#!/bin/bash
# AWS MT Pipeline Deployment Script
# ==================================
# 
# This script provides a comprehensive interface for deploying and managing
# the MT pipeline on AWS EC2 instances using launch templates.
#
# Features:
# - Launch instances with configurable parameters
# - Monitor pipeline progress
# - Download results automatically
# - Manage multiple concurrent runs
#
# Usage:
#   bash aws_deploy.sh launch --template lt-0848abb6db22eebe3 --srr-list srrs.txt --reference reference_mt.fasta
#   bash aws_deploy.sh monitor [instance-id]
#   bash aws_deploy.sh terminate instance-id
#   bash aws_deploy.sh download instance-id [output-dir]

set -euo pipefail

# Script configuration
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/config.yaml"
LOG_FILE="$SCRIPT_DIR/aws_deploy.log"
PYTHON_LAUNCHER="$SCRIPT_DIR/aws_launcher.py"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Logging functions
log() {
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"
}

log_info() {
    echo -e "${BLUE}[INFO]${NC} $*" | tee -a "$LOG_FILE"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $*" | tee -a "$LOG_FILE"
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $*" | tee -a "$LOG_FILE"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $*" | tee -a "$LOG_FILE"
}

# Check dependencies
check_dependencies() {
    local missing_deps=()
    
    # Check for required commands
    for cmd in python3 aws jq; do
        if ! command -v "$cmd" &> /dev/null; then
            missing_deps+=("$cmd")
        fi
    done
    
    # Check for Python packages
    if ! python3 -c "import boto3, yaml" &> /dev/null; then
        missing_deps+=("python3-boto3" "python3-yaml")
    fi
    
    if [[ ${#missing_deps[@]} -gt 0 ]]; then
        log_error "Missing dependencies: ${missing_deps[*]}"
        log_info "Install with: sudo apt-get install -y ${missing_deps[*]// python3-/ python3-pip && pip3 install }"
        return 1
    fi
    
    return 0
}

# Check AWS credentials and configuration
check_aws_config() {
    log_info "Checking AWS configuration..."
    
    if ! aws sts get-caller-identity &> /dev/null; then
        log_error "AWS credentials not configured or invalid"
        log_info "Configure with: aws configure"
        return 1
    fi
    
    local identity
    identity=$(aws sts get-caller-identity --output json)
    local account_id
    account_id=$(echo "$identity" | jq -r '.Account')
    local user_arn
    user_arn=$(echo "$identity" | jq -r '.Arn')
    
    log_success "AWS credentials valid"
    log_info "Account ID: $account_id"
    log_info "User/Role: $user_arn"
    
    return 0
}

# Validate SRR list file
validate_srr_list() {
    local srr_file="$1"
    
    if [[ ! -f "$srr_file" ]]; then
        log_error "SRR list file not found: $srr_file"
        return 1
    fi
    
    # Count valid SRR entries (ignore comments and empty lines)
    local srr_count
    srr_count=$(grep -v '^#' "$srr_file" | grep -v '^[[:space:]]*$' | wc -l)
    
    if [[ $srr_count -eq 0 ]]; then
        log_error "No valid SRR entries found in $srr_file"
        log_info "SRR list should contain one SRR accession per line"
        log_info "Lines starting with # are treated as comments"
        return 1
    fi
    
    log_success "Found $srr_count SRR entries in $srr_file"
    
    # Show first few entries as preview
    log_info "Preview of SRR entries:"
    grep -v '^#' "$srr_file" | grep -v '^[[:space:]]*$' | head -5 | while read -r srr; do
        log_info "  - $srr"
    done
    
    if [[ $srr_count -gt 5 ]]; then
        log_info "  ... and $((srr_count - 5)) more"
    fi
    
    return 0
}

# Validate reference file
validate_reference() {
    local ref_file="$1"
    
    if [[ ! -f "$ref_file" ]]; then
        log_error "Reference file not found: $ref_file"
        return 1
    fi
    
    # Check if it looks like a FASTA file
    if ! grep -q '^>' "$ref_file"; then
        log_error "Reference file does not appear to be in FASTA format"
        return 1
    fi
    
    # Count sequences
    local seq_count
    seq_count=$(grep -c '^>' "$ref_file")
    
    log_success "Reference file validated: $seq_count sequence(s)"
    
    # Show sequence headers
    log_info "Sequence headers:"
    grep '^>' "$ref_file" | head -3 | while read -r header; do
        log_info "  $header"
    done
    
    return 0
}

# Get estimated cost for running the pipeline
estimate_cost() {
    local instance_type="$1"
    local srr_count="$2"
    local parallel_jobs="$3"
    local threads_per_job="$4"
    
    # Rough estimates based on instance type (per hour)
    local cost_per_hour
    case "$instance_type" in
        "m7gd.2xlarge") cost_per_hour=0.7712 ;;
        "m7gd.4xlarge") cost_per_hour=1.5424 ;;
        "m7gd.8xlarge") cost_per_hour=3.0848 ;;
        *) cost_per_hour=1.0 ;;  # Default estimate
    esac
    
    # Estimate runtime based on sample count and parallelization
    local samples_per_hour=$((parallel_jobs * 6))  # Rough estimate: 10 minutes per sample
    local estimated_hours
    estimated_hours=$(echo "scale=2; $srr_count / $samples_per_hour" | bc -l)
    
    # Minimum 0.5 hours
    if (( $(echo "$estimated_hours < 0.5" | bc -l) )); then
        estimated_hours=0.5
    fi
    
    local estimated_cost
    estimated_cost=$(echo "scale=2; $estimated_hours * $cost_per_hour" | bc -l)
    
    log_info "Cost Estimation:"
    log_info "  Instance Type: $instance_type (\$${cost_per_hour}/hour)"
    log_info "  Estimated Runtime: ${estimated_hours} hours"
    log_info "  Estimated Cost: \$${estimated_cost}"
    log_info "  (Note: This is a rough estimate, actual costs may vary)"
}

# Launch instance with MT pipeline
launch_instance() {
    local template_id="$1"
    local srr_list="$2" 
    local reference="$3"
    local instance_name="${4:-}"
    local jobs="${5:-2}"
    local threads="${6:-4}"
    local preset="${7:-}"
    
    log_info "Launching MT Pipeline instance..."
    log_info "Template: $template_id"
    log_info "SRR List: $srr_list"
    log_info "Reference: $reference"
    log_info "Jobs: $jobs, Threads: $threads"
    
    # Validate inputs
    if ! validate_srr_list "$srr_list"; then
        return 1
    fi
    
    if ! validate_reference "$reference"; then
        return 1
    fi
    
    # Count SRRs for cost estimation
    local srr_count
    srr_count=$(grep -v '^#' "$srr_list" | grep -v '^[[:space:]]*$' | wc -l)
    
    # Get instance type from template (simplified - would need AWS API call for real implementation)
    local instance_type="m7gd.2xlarge"  # Default from template
    
    # Show cost estimate
    estimate_cost "$instance_type" "$srr_count" "$jobs" "$threads"
    
    # Confirm launch
    echo -e "${YELLOW}Do you want to proceed with launching the instance? [y/N]${NC}"
    read -r confirm
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
        log_info "Launch cancelled by user"
        return 0
    fi
    
    # Build Python launcher command
    local launcher_cmd="python3 $PYTHON_LAUNCHER"
    
    if [[ -f "$CONFIG_FILE" ]]; then
        launcher_cmd+=" --config $CONFIG_FILE"
    fi
    
    launcher_cmd+=" --template $template_id"
    launcher_cmd+=" --srr-list $srr_list"
    launcher_cmd+=" --reference $reference"
    launcher_cmd+=" --jobs $jobs"
    launcher_cmd+=" --threads $threads"
    
    if [[ -n "$instance_name" ]]; then
        launcher_cmd+=" --name $instance_name"
    fi
    
    # Launch instance
    log_info "Executing: $launcher_cmd"
    
    if eval "$launcher_cmd"; then
        log_success "Instance launch initiated successfully"
        log_info "Use 'bash aws_deploy.sh monitor' to check status"
        return 0
    else
        log_error "Failed to launch instance"
        return 1
    fi
}

# Monitor instances
monitor_instances() {
    local specific_instance="$1"
    
    log_info "Monitoring MT Pipeline instances..."
    
    local monitor_cmd="python3 $PYTHON_LAUNCHER"
    if [[ -f "$CONFIG_FILE" ]]; then
        monitor_cmd+=" --config $CONFIG_FILE"
    fi
    monitor_cmd+=" --monitor"
    
    if ! eval "$monitor_cmd"; then
        log_error "Failed to get instance status"
        return 1
    fi
    
    return 0
}

# Terminate instance
terminate_instance() {
    local instance_id="$1"
    
    log_warning "Terminating instance: $instance_id"
    
    echo -e "${YELLOW}Are you sure you want to terminate instance $instance_id? [y/N]${NC}"
    read -r confirm
    if [[ ! "$confirm" =~ ^[Yy]$ ]]; then
        log_info "Termination cancelled by user"
        return 0
    fi
    
    local terminate_cmd="python3 $PYTHON_LAUNCHER"
    if [[ -f "$CONFIG_FILE" ]]; then
        terminate_cmd+=" --config $CONFIG_FILE"
    fi
    terminate_cmd+=" --terminate $instance_id"
    
    if eval "$terminate_cmd"; then
        log_success "Instance termination initiated"
        return 0
    else
        log_error "Failed to terminate instance"
        return 1
    fi
}

# Download results from instance
download_results() {
    local instance_id="$1"
    local output_dir="${2:-./results}"
    
    log_info "Downloading results from instance: $instance_id"
    log_info "Output directory: $output_dir"
    
    # This would require SSH access to the instance
    # For now, provide instructions
    log_info "To download results manually:"
    log_info "1. Get instance public IP:"
    log_info "   aws ec2 describe-instances --instance-ids $instance_id --query 'Reservations[0].Instances[0].PublicIpAddress'"
    log_info "2. Connect via SSH:"
    log_info "   ssh -i your-key.pem ubuntu@<public-ip>"
    log_info "3. Copy results:"
    log_info "   scp -r -i your-key.pem ubuntu@<public-ip>:/mnt/data/mt_results_* $output_dir/"
    
    log_warning "Automatic download not implemented yet - use manual instructions above"
    return 0
}

# List available launch templates
list_templates() {
    log_info "Available launch templates:"
    
    local list_cmd="python3 $PYTHON_LAUNCHER"
    if [[ -f "$CONFIG_FILE" ]]; then
        list_cmd+=" --config $CONFIG_FILE"
    fi
    list_cmd+=" --list-templates"
    
    eval "$list_cmd"
}

# Get template details
template_details() {
    local template_id="$1"
    
    log_info "Getting details for template: $template_id"
    
    local details_cmd="python3 $PYTHON_LAUNCHER"
    if [[ -f "$CONFIG_FILE" ]]; then
        details_cmd+=" --config $CONFIG_FILE"
    fi
    details_cmd+=" --template-details $template_id"
    
    eval "$details_cmd"
}

# Show usage information
show_usage() {
    cat << EOF
AWS MT Pipeline Deployment Tool
===============================

Usage: $0 <command> [options]

Commands:
  launch      Launch new instance with MT pipeline
  monitor     Monitor running instances
  terminate   Terminate specific instance
  download    Download results from instance
  templates   List available launch templates
  details     Get launch template details
  help        Show this help message

Launch Options:
  --template ID         EC2 launch template ID (required)
  --srr-list FILE       Path to SRR list file (required)
  --reference FILE      Path to reference FASTA file (required)
  --name NAME           Instance name (optional)
  --jobs N              Number of parallel jobs (default: 2)
  --threads N           Threads per job (default: 4)
  --preset NAME         Use predefined configuration (test|medium|large|throughput)

Examples:
  # Launch with basic configuration
  $0 launch --template lt-0848abb6db22eebe3 --srr-list ../scripts/srrs.txt --reference ../reference/reference_mt.fasta

  # Launch with custom parallelization
  $0 launch --template lt-0848abb6db22eebe3 --srr-list ../scripts/srrs.txt --reference ../reference/reference_mt.fasta --jobs 4 --threads 2

  # Launch with preset configuration
  $0 launch --template lt-0848abb6db22eebe3 --srr-list ../scripts/srrs.txt --reference ../reference/reference_mt.fasta --preset large

  # Monitor all instances
  $0 monitor

  # Terminate specific instance
  $0 terminate i-1234567890abcdef0

  # Download results
  $0 download i-1234567890abcdef0 ./my_results/

  # List available templates
  $0 templates

  # Get template details
  $0 details lt-0848abb6db22eebe3

Configuration:
  Edit $CONFIG_FILE to customize default settings.

For more information, see the README.md file.
EOF
}

# Main command dispatcher
main() {
    # Check dependencies first
    if ! check_dependencies; then
        exit 1
    fi
    
    # Check AWS configuration
    if ! check_aws_config; then
        exit 1
    fi
    
    # Parse command
    if [[ $# -eq 0 ]]; then
        show_usage
        exit 1
    fi
    
    local command="$1"
    shift
    
    case "$command" in
        "launch")
            # Parse launch arguments
            local template_id=""
            local srr_list=""
            local reference=""
            local instance_name=""
            local jobs="2"
            local threads="4"
            local preset=""
            
            while [[ $# -gt 0 ]]; do
                case "$1" in
                    --template) template_id="$2"; shift 2 ;;
                    --srr-list) srr_list="$2"; shift 2 ;;
                    --reference) reference="$2"; shift 2 ;;
                    --name) instance_name="$2"; shift 2 ;;
                    --jobs) jobs="$2"; shift 2 ;;
                    --threads) threads="$2"; shift 2 ;;
                    --preset) preset="$2"; shift 2 ;;
                    *) log_error "Unknown option: $1"; show_usage; exit 1 ;;
                esac
            done
            
            if [[ -z "$template_id" || -z "$srr_list" || -z "$reference" ]]; then
                log_error "Missing required arguments for launch command"
                log_info "Required: --template, --srr-list, --reference"
                exit 1
            fi
            
            launch_instance "$template_id" "$srr_list" "$reference" "$instance_name" "$jobs" "$threads" "$preset"
            ;;
            
        "monitor")
            local instance_id="${1:-}"
            monitor_instances "$instance_id"
            ;;
            
        "terminate")
            if [[ $# -eq 0 ]]; then
                log_error "Instance ID required for terminate command"
                exit 1
            fi
            terminate_instance "$1"
            ;;
            
        "download")
            if [[ $# -eq 0 ]]; then
                log_error "Instance ID required for download command"
                exit 1
            fi
            local output_dir="${2:-./results}"
            download_results "$1" "$output_dir"
            ;;
            
        "templates")
            list_templates
            ;;
            
        "details")
            if [[ $# -eq 0 ]]; then
                log_error "Template ID required for details command"
                exit 1
            fi
            template_details "$1"
            ;;
            
        "help"|"-h"|"--help")
            show_usage
            ;;
            
        *)
            log_error "Unknown command: $command"
            show_usage
            exit 1
            ;;
    esac
}

# Run main function with all arguments
main "$@"
