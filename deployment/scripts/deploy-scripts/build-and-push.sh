#!/bin/bash
# Build and Push Docker Container to AWS ECR
# 
# This script builds the mitochondrial pipeline container and pushes it to ECR

set -euo pipefail

# Configuration
AWS_REGION=${AWS_REGION:-us-east-1}
ECR_REPOSITORY=${ECR_REPOSITORY:-mito-pipeline-aws}
IMAGE_TAG=${IMAGE_TAG:-latest}
DOCKERFILE=${DOCKERFILE:-Dockerfile}

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'
BOLD='\033[1m'

print_header() {
    echo -e "${CYAN}============================================${NC}"
    echo -e "${CYAN}🐳 Docker Build and Push to AWS ECR${NC}"
    echo -e "${CYAN}============================================${NC}"
}

log_info() {
    echo -e "${BLUE}ℹ️  $1${NC}"
}

log_success() {
    echo -e "${GREEN}✅ $1${NC}"
}

log_error() {
    echo -e "${RED}❌ $1${NC}"
}

# Check prerequisites
check_prerequisites() {
    log_info "Checking prerequisites..."
    
    # Check Docker
    if ! command -v docker >/dev/null 2>&1; then
        log_error "Docker is not installed"
        exit 1
    fi
    
    # Check AWS CLI
    if ! command -v aws >/dev/null 2>&1; then
        log_error "AWS CLI is not installed"
        exit 1
    fi
    
    # Check AWS credentials
    if ! aws sts get-caller-identity >/dev/null 2>&1; then
        log_error "AWS credentials not configured"
        exit 1
    fi
    
    log_success "Prerequisites check passed"
}

# Get AWS account ID
get_account_id() {
    ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
    log_info "AWS Account ID: $ACCOUNT_ID"
}

# Create ECR repository if it doesn't exist
create_ecr_repository() {
    log_info "Checking ECR repository: $ECR_REPOSITORY"
    
    if ! aws ecr describe-repositories --repository-names "$ECR_REPOSITORY" --region "$AWS_REGION" >/dev/null 2>&1; then
        log_info "Creating ECR repository: $ECR_REPOSITORY"
        aws ecr create-repository \
            --repository-name "$ECR_REPOSITORY" \
            --region "$AWS_REGION" \
            --image-scanning-configuration scanOnPush=true \
            --encryption-configuration encryptionType=AES256
        log_success "ECR repository created"
    else
        log_success "ECR repository already exists"
    fi
}

# Login to ECR
login_to_ecr() {
    log_info "Logging in to ECR..."
    aws ecr get-login-password --region "$AWS_REGION" | \
        docker login --username AWS --password-stdin "$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com"
    log_success "Logged in to ECR"
}

# Build Docker image
build_image() {
    local full_image_name="$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/$ECR_REPOSITORY:$IMAGE_TAG"
    
    log_info "Building Docker image..."
    log_info "Image name: $full_image_name"
    log_info "Dockerfile: $DOCKERFILE"
    
    # Build with build args
    docker build \
        --build-arg BUILD_DATE="$(date -u +'%Y-%m-%dT%H:%M:%SZ')" \
        --build-arg VCS_REF="$(git rev-parse --short HEAD 2>/dev/null || echo 'unknown')" \
        --tag "$full_image_name" \
        --tag "$ECR_REPOSITORY:$IMAGE_TAG" \
        --tag "$ECR_REPOSITORY:latest" \
        --file "$DOCKERFILE" \
        .
    
    log_success "Docker image built successfully"
    
    # Show image details
    log_info "Image details:"
    docker images "$ECR_REPOSITORY" --format "table {{.Repository}}\t{{.Tag}}\t{{.Size}}\t{{.CreatedSince}}"
}

# Test the built image
test_image() {
    log_info "Testing built image..."
    
    # Run basic functionality test
    if docker run --rm "$ECR_REPOSITORY:$IMAGE_TAG" help >/dev/null 2>&1; then
        log_success "Image test passed"
    else
        log_error "Image test failed"
        exit 1
    fi
    
    # Run benchmark test
    log_info "Running container benchmark..."
    docker run --rm "$ECR_REPOSITORY:$IMAGE_TAG" benchmark
}

# Push image to ECR
push_image() {
    local full_image_name="$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/$ECR_REPOSITORY:$IMAGE_TAG"
    
    log_info "Pushing image to ECR..."
    docker push "$full_image_name"
    
    # Also push latest tag
    if [[ "$IMAGE_TAG" != "latest" ]]; then
        docker tag "$full_image_name" "$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/$ECR_REPOSITORY:latest"
        docker push "$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/$ECR_REPOSITORY:latest"
    fi
    
    log_success "Image pushed to ECR successfully"
    
    # Show repository details
    log_info "ECR repository details:"
    aws ecr describe-images \
        --repository-name "$ECR_REPOSITORY" \
        --region "$AWS_REGION" \
        --query 'imageDetails[0].{Tags:imageTags,Size:imageSizeInBytes,Pushed:imagePushedAt}' \
        --output table
}

# Clean up local images (optional)
cleanup() {
    local cleanup_choice="${1:-prompt}"
    
    if [[ "$cleanup_choice" == "prompt" ]]; then
        echo -e "${YELLOW}Do you want to clean up local Docker images? (y/N)${NC}"
        read -r response
        if [[ "$response" =~ ^[yY]([eE][sS])?$ ]]; then
            cleanup_choice="yes"
        fi
    fi
    
    if [[ "$cleanup_choice" == "yes" ]]; then
        log_info "Cleaning up local Docker images..."
        docker rmi "$ECR_REPOSITORY:$IMAGE_TAG" "$ECR_REPOSITORY:latest" || true
        docker rmi "$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/$ECR_REPOSITORY:$IMAGE_TAG" || true
        docker rmi "$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/$ECR_REPOSITORY:latest" || true
        log_success "Local images cleaned up"
    fi
}

# Generate deployment files
generate_deployment_files() {
    log_info "Generating deployment files..."
    
    local full_image_name="$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/$ECR_REPOSITORY:$IMAGE_TAG"
    
    # Update ECS task definition
    if [[ -f "aws-ecs-task-definition.json" ]]; then
        sed -i.bak "s|ACCOUNT_ID|$ACCOUNT_ID|g" aws-ecs-task-definition.json
        sed -i.bak "s|REGION|$AWS_REGION|g" aws-ecs-task-definition.json
        log_success "ECS task definition updated"
    fi
    
    # Update Batch job definition
    if [[ -f "aws-batch-job-definition.json" ]]; then
        sed -i.bak "s|ACCOUNT_ID|$ACCOUNT_ID|g" aws-batch-job-definition.json
        sed -i.bak "s|REGION|$AWS_REGION|g" aws-batch-job-definition.json
        log_success "Batch job definition updated"
    fi
    
    # Create docker-compose override for ECR
    cat > docker-compose.ecr.yml << EOF
version: '3.8'
services:
  mito-pipeline:
    image: $full_image_name
  
  worker-1:
    image: $full_image_name
  
  worker-2:
    image: $full_image_name
EOF
    log_success "Docker Compose ECR override created"
}

# Usage information
usage() {
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Options:"
    echo "  -r, --region REGION       AWS region (default: us-east-1)"
    echo "  -n, --repository NAME     ECR repository name (default: mito-pipeline-aws)"
    echo "  -t, --tag TAG            Image tag (default: latest)"
    echo "  -f, --dockerfile FILE    Dockerfile path (default: Dockerfile)"
    echo "  --no-test               Skip image testing"
    echo "  --no-push               Build only, don't push to ECR"
    echo "  --cleanup               Clean up local images after push"
    echo "  -h, --help              Show this help message"
    echo ""
    echo "Examples:"
    echo "  $0                                      # Build and push with defaults"
    echo "  $0 -t v1.2.3                          # Build and push with specific tag"
    echo "  $0 --no-push                          # Build and test only"
    echo "  $0 -r us-west-2 -n my-pipeline        # Custom region and repository"
}

# Parse command line arguments
parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case $1 in
            -r|--region)
                AWS_REGION="$2"
                shift 2
                ;;
            -n|--repository)
                ECR_REPOSITORY="$2"
                shift 2
                ;;
            -t|--tag)
                IMAGE_TAG="$2"
                shift 2
                ;;
            -f|--dockerfile)
                DOCKERFILE="$2"
                shift 2
                ;;
            --no-test)
                SKIP_TEST=true
                shift
                ;;
            --no-push)
                SKIP_PUSH=true
                shift
                ;;
            --cleanup)
                AUTO_CLEANUP=yes
                shift
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                echo -e "${RED}Unknown option: $1${NC}"
                usage
                exit 1
                ;;
        esac
    done
}

# Main execution
main() {
    print_header
    
    # Parse arguments
    parse_arguments "$@"
    
    # Display configuration
    log_info "Configuration:"
    echo "  AWS Region: $AWS_REGION"
    echo "  ECR Repository: $ECR_REPOSITORY"
    echo "  Image Tag: $IMAGE_TAG"
    echo "  Dockerfile: $DOCKERFILE"
    echo ""
    
    # Execute pipeline
    check_prerequisites
    get_account_id
    
    if [[ "${SKIP_PUSH:-false}" != "true" ]]; then
        create_ecr_repository
        login_to_ecr
    fi
    
    build_image
    
    if [[ "${SKIP_TEST:-false}" != "true" ]]; then
        test_image
    fi
    
    if [[ "${SKIP_PUSH:-false}" != "true" ]]; then
        push_image
        generate_deployment_files
    fi
    
    if [[ -n "${AUTO_CLEANUP:-}" ]]; then
        cleanup "$AUTO_CLEANUP"
    else
        cleanup
    fi
    
    log_success "Build and push completed successfully!"
    
    if [[ "${SKIP_PUSH:-false}" != "true" ]]; then
        echo ""
        log_info "Next steps:"
        echo "  1. Deploy with ECS: aws ecs register-task-definition --cli-input-json file://aws-ecs-task-definition.json"
        echo "  2. Deploy with Batch: aws batch register-job-definition --cli-input-json file://aws-batch-job-definition.json"
        echo "  3. Use with docker-compose: docker-compose -f docker-compose.yml -f docker-compose.ecr.yml up"
    fi
}

# Execute main function with all arguments
main "$@"
