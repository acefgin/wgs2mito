#!/usr/bin/env bash
# Mito Pipeline Shell Aliases
# Source this file to get convenient aliases for your default mito-pipeline-aws setup

# Your default headless processing command
alias mito-run='docker run -d \
    -v $(pwd)/data:/data:ro \
    -v /mnt/data/results:/pipeline/results:rw \
    -e PARALLEL_JOBS=8 \
    -e THREADS_PER_JOB=1 \
    -e ENABLE_ALIGNMENT_MODE=true \
    -e ALIGNMENT_MODE=adaptive \
    mito-pipeline-aws process /data/accession_lst.txt'

# Variation with custom input file
alias mito-run-file='function _mito_run_file() { 
    docker run -d \
        -v $(pwd)/data:/data:ro \
        -v /mnt/data/results:/pipeline/results:rw \
        -e PARALLEL_JOBS=8 \
        -e THREADS_PER_JOB=1 \
        -e ENABLE_ALIGNMENT_MODE=true \
        -e ALIGNMENT_MODE=adaptive \
        mito-pipeline-aws process "$1"; 
}; _mito_run_file'

# Interactive mode with your settings
alias mito-interactive='docker run -it --rm \
    -v $(pwd)/data:/data:ro \
    -v /mnt/data/results:/pipeline/results:rw \
    -e PARALLEL_JOBS=8 \
    -e THREADS_PER_JOB=1 \
    -e ENABLE_ALIGNMENT_MODE=true \
    -e ALIGNMENT_MODE=adaptive \
    mito-pipeline-aws interactive'

# Legacy alignment-free mode (fast)
alias mito-run-fast='docker run -d \
    -v $(pwd)/data:/data:ro \
    -v /mnt/data/results:/pipeline/results:rw \
    -e PARALLEL_JOBS=8 \
    -e THREADS_PER_JOB=1 \
    -e ENABLE_ALIGNMENT_MODE=false \
    mito-pipeline-aws process /data/accession_lst.txt'

# Monitor last container
alias mito-logs='docker logs -f $(docker ps -l -q)'

# Check running containers
alias mito-status='docker ps | grep mito-pipeline'

# Stop all mito pipeline containers
alias mito-stop='docker stop $(docker ps -q --filter "ancestor=mito-pipeline-aws")'

# Show results directory
alias mito-results='ls -la /mnt/data/results/'

# Show FASTA files
alias mito-fasta='ls -la /mnt/data/results/mito_fasta/'

# Clean up results directory
alias mito-clean='function _mito_clean() {
    echo "WARNING: This will delete ALL files in /mnt/data/results/"
    echo "Are you sure? (y/N):"
    read -r response
    if [[ "$response" =~ ^[Yy]$ ]]; then
        echo "Cleaning up /mnt/data/results/..."
        rm -rf /mnt/data/results/*
        echo "Results directory cleaned!"
    else
        echo "Cleanup cancelled."
    fi
}; _mito_clean'

# Force clean without confirmation (use with caution!)
alias mito-clean-force='rm -rf /mnt/data/results/* && echo "Results directory force cleaned!"'

# Clean only old results (older than 7 days)
alias mito-clean-old='find /mnt/data/results -type f -mtime +7 -delete && echo "Old results (>7 days) cleaned!"'

# Update only scripts folder with no cache (rebuilds scripts layer only)
alias mito-update-scripts='docker build --no-cache --target stage-1 -t mito-pipeline-aws .'

echo "Mito Pipeline aliases loaded! Available commands:"
echo ""
echo "  mito-run           - Run with your default settings (PARALLEL_JOBS=8, THREADS_PER_JOB=1)"
echo "  mito-run-file FILE - Run with custom input file"
echo "  mito-interactive   - Interactive mode with your settings"
echo "  mito-run-fast      - Legacy alignment-free mode (faster)"
echo "  mito-logs          - Show logs from last container"
echo "  mito-status        - Show running containers"
echo "  mito-stop          - Stop all mito containers"
echo "  mito-results       - List results directory"
echo "  mito-fasta         - List FASTA output files"
echo "  mito-clean         - Clean results directory (with confirmation)"
echo "  mito-clean-force   - Force clean results directory (no confirmation)"
echo "  mito-clean-old     - Clean old results (>7 days)"
echo "  mito-update-scripts- Update scripts folder only (no-cache rebuild)"
echo ""
echo "Your default command is now just: mito-run"
