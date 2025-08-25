#!/usr/bin/env bash
# Default Mito Pipeline Runner
# This script provides your preferred default settings for running the mito-pipeline-aws container

set -euo pipefail

# Default configuration (can be overridden by environment variables)
DEFAULT_PARALLEL_JOBS="${PARALLEL_JOBS:-8}"
DEFAULT_THREADS_PER_JOB="${THREADS_PER_JOB:-1}"
DEFAULT_DATA_DIR="${DATA_DIR:-$(pwd)/data}"
DEFAULT_RESULTS_DIR="${RESULTS_DIR:-/mnt/data/results}"
DEFAULT_INPUT_FILE="${INPUT_FILE:-/data/accession_lst.txt}"

# Docker image
IMAGE_NAME="${DOCKER_IMAGE:-mito-pipeline-aws}"

# Function to show usage
show_usage() {
    cat << EOF
Usage: $0 [OPTIONS] [INPUT_FILE]

Default Mito Pipeline Runner with your preferred settings:
- PARALLEL_JOBS=8
- THREADS_PER_JOB=1  
- Data: $(pwd)/data -> /data
- Results: /mnt/data/results -> /pipeline/results

Options:
  -d, --detached     Run in detached mode (default)
  -i, --interactive  Run in interactive mode
  -f, --foreground   Run in foreground mode
  -j, --jobs N       Set parallel jobs (default: 8)
  -t, --threads N    Set threads per job (default: 1)
  --data-dir DIR     Set data directory (default: $(pwd)/data)
  --results-dir DIR  Set results directory (default: /mnt/data/results)
  -h, --help         Show this help message

Examples:
  $0                                    # Run with defaults
  $0 /data/my_samples.txt              # Use custom input file
  $0 -j 4 -t 2                        # Use 4 parallel jobs, 2 threads each
  $0 --interactive                     # Run in interactive mode
  $0 --data-dir /my/data --detached    # Custom data directory, detached

Environment Variables:
  PARALLEL_JOBS     Number of parallel jobs (default: 8)
  THREADS_PER_JOB   Threads per job (default: 1)
  DATA_DIR          Data directory (default: $(pwd)/data)
  RESULTS_DIR       Results directory (default: /mnt/data/results)
  DOCKER_IMAGE      Docker image name (default: mito-pipeline-aws)
EOF
}

# Parse command line arguments
DETACHED=true
INTERACTIVE=false
PARALLEL_JOBS="$DEFAULT_PARALLEL_JOBS"
THREADS_PER_JOB="$DEFAULT_THREADS_PER_JOB"
DATA_DIR="$DEFAULT_DATA_DIR"
RESULTS_DIR="$DEFAULT_RESULTS_DIR"
INPUT_FILE="$DEFAULT_INPUT_FILE"

while [[ $# -gt 0 ]]; do
    case $1 in
        -d|--detached)
            DETACHED=true
            INTERACTIVE=false
            shift
            ;;
        -i|--interactive)
            DETACHED=false
            INTERACTIVE=true
            shift
            ;;
        -f|--foreground)
            DETACHED=false
            INTERACTIVE=false
            shift
            ;;
        -j|--jobs)
            PARALLEL_JOBS="$2"
            shift 2
            ;;
        -t|--threads)
            THREADS_PER_JOB="$2"
            shift 2
            ;;
        --data-dir)
            DATA_DIR="$2"
            shift 2
            ;;
        --results-dir)
            RESULTS_DIR="$2"
            shift 2
            ;;
        -h|--help)
            show_usage
            exit 0
            ;;
        -*)
            echo "Unknown option: $1"
            show_usage
            exit 1
            ;;
        *)
            INPUT_FILE="$1"
            shift
            ;;
    esac
done

# Build Docker command
DOCKER_CMD="docker run"

# Add mode flags
if [[ "$DETACHED" == "true" ]]; then
    DOCKER_CMD="$DOCKER_CMD -d"
elif [[ "$INTERACTIVE" == "true" ]]; then
    DOCKER_CMD="$DOCKER_CMD -it"
fi

# Add volume mounts
DOCKER_CMD="$DOCKER_CMD -v $DATA_DIR:/data:ro"
DOCKER_CMD="$DOCKER_CMD -v $RESULTS_DIR:/pipeline/results:rw"

# Add environment variables
DOCKER_CMD="$DOCKER_CMD -e PARALLEL_JOBS=$PARALLEL_JOBS"
DOCKER_CMD="$DOCKER_CMD -e THREADS_PER_JOB=$THREADS_PER_JOB"
DOCKER_CMD="$DOCKER_CMD -e ENABLE_ALIGNMENT_MODE=true"
DOCKER_CMD="$DOCKER_CMD -e ALIGNMENT_MODE=adaptive"

# Add image and command
DOCKER_CMD="$DOCKER_CMD $IMAGE_NAME"

if [[ "$INTERACTIVE" == "true" ]]; then
    DOCKER_CMD="$DOCKER_CMD interactive"
else
    DOCKER_CMD="$DOCKER_CMD process $INPUT_FILE"
fi

# Show what we're running
echo "Running Mito Pipeline with your default settings:"
echo "  Parallel Jobs: $PARALLEL_JOBS"
echo "  Threads per Job: $THREADS_PER_JOB"
echo "  Data Directory: $DATA_DIR"
echo "  Results Directory: $RESULTS_DIR"
echo "  Input File: $INPUT_FILE"
echo "  Mode: $([ "$DETACHED" == "true" ] && echo "Detached" || ([ "$INTERACTIVE" == "true" ] && echo "Interactive" || echo "Foreground"))"
echo ""
echo "Command: $DOCKER_CMD"
echo ""

# Execute the command
eval "$DOCKER_CMD"

# Show result
if [[ "$DETACHED" == "true" ]]; then
    echo ""
    echo "Pipeline started in detached mode. Check progress with:"
    echo "  docker logs -f \$(docker ps -l -q)"
    echo ""
    echo "Results will be saved to: $RESULTS_DIR"
fi
