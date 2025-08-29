#!/usr/bin/env bash
# Mito Pipeline Shell Aliases - Enhanced for Robust Pipeline
# Source this file to get convenient aliases for your improved mito-pipeline-aws setup
# Now includes reference mounting and enhanced environment toggles

# Your default headless processing command with enhanced pipeline features
alias mito-run='docker run -d \
    -v $(pwd)/data:/data:ro \
    -v $(pwd)/reference:/pipeline/reference:ro \
    -v /mnt/data/results:/pipeline/results:rw \
    -e PARALLEL_JOBS=8 \
    -e THREADS_PER_JOB=4 \
    -e ENABLE_ALIGNMENT_MODE=true \
    -e ALIGNMENT_MODE=adaptive \
    -e CALL_CONSENSUS=1 \
    -e MARKDUP=1 \
    -e FAST_PATH_ONLY=1 \
    -e MIN_FREE_GB=30 \
    -e MAX_RETRIES=3 \
    mito-pipeline-aws process /data/accession_lst.txt'

# Variation with custom input file
alias mito-run-file='function _mito_run_file() { 
    docker run -d \
        -v $(pwd)/data:/data:ro \
        -v $(pwd)/reference:/pipeline/reference:ro \
        -v /mnt/data/results:/pipeline/results:rw \
        -e PARALLEL_JOBS=8 \
        -e THREADS_PER_JOB=4 \
        -e ENABLE_ALIGNMENT_MODE=true \
        -e ALIGNMENT_MODE=adaptive \
        -e CALL_CONSENSUS=1 \
        -e MARKDUP=1 \
        -e FAST_PATH_ONLY=1 \
        -e MIN_FREE_GB=30 \
        -e MAX_RETRIES=3 \
        mito-pipeline-aws process "$1"; 
}; _mito_run_file'

# Interactive mode with your settings
alias mito-interactive='docker run -it --rm \
    -v $(pwd)/data:/data:ro \
    -v $(pwd)/reference:/pipeline/reference:ro \
    -v /mnt/data/results:/pipeline/results:rw \
    -e PARALLEL_JOBS=8 \
    -e THREADS_PER_JOB=4 \
    -e ENABLE_ALIGNMENT_MODE=true \
    -e ALIGNMENT_MODE=adaptive \
    -e CALL_CONSENSUS=1 \
    -e MARKDUP=1 \
    -e FAST_PATH_ONLY=1 \
    -e MIN_FREE_GB=30 \
    -e MAX_RETRIES=3 \
    mito-pipeline-aws interactive'

# Fast path only mode (no FASTQ fallback, fast but limited)
alias mito-run-fast='docker run -d \
    -v $(pwd)/data:/data:ro \
    -v $(pwd)/reference:/pipeline/reference:ro \
    -v /mnt/data/results:/pipeline/results:rw \
    -e PARALLEL_JOBS=8 \
    -e THREADS_PER_JOB=4 \
    -e ENABLE_ALIGNMENT_MODE=true \
    -e ALIGNMENT_MODE=adaptive \
    -e CALL_CONSENSUS=0 \
    -e MARKDUP=0 \
    -e FAST_PATH_ONLY=1 \
    -e MIN_FREE_GB=20 \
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

# Show BAM files
alias mito-bam='ls -la /mnt/data/results/bam/'

# Show SRA cache
alias mito-cache='ls -la /mnt/data/results/sra_cache/'

# Show temp files
alias mito-temp='ls -la /mnt/data/results/temp/'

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

# New enhanced pipeline aliases
# High-performance mode (more resources, consensus enabled)
alias mito-run-high='docker run -d \
    -v $(pwd)/data:/data:ro \
    -v $(pwd)/reference:/pipeline/reference:ro \
    -v /mnt/data/results:/pipeline/results:rw \
    -e PARALLEL_JOBS=4 \
    -e THREADS_PER_JOB=8 \
    -e ENABLE_ALIGNMENT_MODE=true \
    -e ALIGNMENT_MODE=adaptive \
    -e CALL_CONSENSUS=1 \
    -e MARKDUP=1 \
    -e FAST_PATH_ONLY=1 \
    -e MIN_FREE_GB=50 \
    -e MAX_RETRIES=5 \
    mito-pipeline-aws process /data/accession_lst.txt'

# Conservative mode (lower resource usage)
alias mito-run-conservative='docker run -d \
    -v $(pwd)/data:/data:ro \
    -v $(pwd)/reference:/pipeline/reference:ro \
    -v /mnt/data/results:/pipeline/results:rw \
    -e PARALLEL_JOBS=2 \
    -e THREADS_PER_JOB=2 \
    -e ENABLE_ALIGNMENT_MODE=true \
    -e ALIGNMENT_MODE=adaptive \
    -e CALL_CONSENSUS=0 \
    -e MARKDUP=0 \
    -e FAST_PATH_ONLY=1 \
    -e MIN_FREE_GB=20 \
    -e MAX_RETRIES=3 \
    mito-pipeline-aws process /data/accession_lst.txt'

# Debug mode (single job, verbose output)
alias mito-run-debug='docker run -it --rm \
    -v $(pwd)/data:/data:ro \
    -v $(pwd)/reference:/pipeline/reference:ro \
    -v /mnt/data/results:/pipeline/results:rw \
    -e PARALLEL_JOBS=1 \
    -e THREADS_PER_JOB=1 \
    -e ENABLE_ALIGNMENT_MODE=true \
    -e ALIGNMENT_MODE=adaptive \
    -e CALL_CONSENSUS=1 \
    -e MARKDUP=1 \
    -e FAST_PATH_ONLY=1 \
    -e MIN_FREE_GB=10 \
    -e MAX_RETRIES=1 \
    mito-pipeline-aws process /data/accession_lst.txt'

# Subspecies-specific aliases for targeted analysis with enhanced pipeline
alias mito-run-mus='docker run -d \
    -v $(pwd)/data:/data:ro \
    -v $(pwd)/reference:/pipeline/reference:ro \
    -v /mnt/data/results:/pipeline/results:rw \
    -e PARALLEL_JOBS=8 \
    -e THREADS_PER_JOB=4 \
    -e ENABLE_ALIGNMENT_MODE=true \
    -e ALIGNMENT_MODE=adaptive \
    -e SUBSPECIES_REF=musculus \
    -e ENABLE_SUBSPECIES_DETECTION=false \
    -e CALL_CONSENSUS=1 \
    -e MARKDUP=1 \
    -e FAST_PATH_ONLY=1 \
    -e MIN_FREE_GB=30 \
    -e MAX_RETRIES=3 \
    mito-pipeline-aws process /data/accession_lst.txt'

alias mito-run-cas='docker run -d \
    -v $(pwd)/data:/data:ro \
    -v $(pwd)/reference:/pipeline/reference:ro \
    -v /mnt/data/results:/pipeline/results:rw \
    -e PARALLEL_JOBS=8 \
    -e THREADS_PER_JOB=4 \
    -e ENABLE_ALIGNMENT_MODE=true \
    -e ALIGNMENT_MODE=adaptive \
    -e SUBSPECIES_REF=castaneus \
    -e ENABLE_SUBSPECIES_DETECTION=false \
    -e CALL_CONSENSUS=1 \
    -e MARKDUP=1 \
    -e FAST_PATH_ONLY=1 \
    -e MIN_FREE_GB=30 \
    -e MAX_RETRIES=3 \
    mito-pipeline-aws process /data/accession_lst.txt'

alias mito-run-dom='docker run -d \
    -v $(pwd)/data:/data:ro \
    -v $(pwd)/reference:/pipeline/reference:ro \
    -v /mnt/data/results:/pipeline/results:rw \
    -e PARALLEL_JOBS=8 \
    -e THREADS_PER_JOB=4 \
    -e ENABLE_ALIGNMENT_MODE=true \
    -e ALIGNMENT_MODE=adaptive \
    -e SUBSPECIES_REF=domesticus \
    -e ENABLE_SUBSPECIES_DETECTION=false \
    -e CALL_CONSENSUS=1 \
    -e MARKDUP=1 \
    -e FAST_PATH_ONLY=1 \
    -e MIN_FREE_GB=30 \
    -e MAX_RETRIES=3 \
    mito-pipeline-aws process /data/accession_lst.txt'

# Subspecies-specific with custom file input
alias mito-run-mus-file='function _mito_run_mus_file() { 
    docker run -d \
        -v $(pwd)/data:/data:ro \
        -v $(pwd)/reference:/pipeline/reference:ro \
        -v /mnt/data/results:/pipeline/results:rw \
        -e PARALLEL_JOBS=8 \
        -e THREADS_PER_JOB=4 \
        -e ENABLE_ALIGNMENT_MODE=true \
        -e ALIGNMENT_MODE=adaptive \
        -e SUBSPECIES_REF=musculus \
        -e ENABLE_SUBSPECIES_DETECTION=false \
        -e CALL_CONSENSUS=1 \
        -e MARKDUP=1 \
        -e FAST_PATH_ONLY=1 \
        -e MIN_FREE_GB=30 \
        -e MAX_RETRIES=3 \
        mito-pipeline-aws process "$1"; 
}; _mito_run_mus_file'

alias mito-run-cas-file='function _mito_run_cas_file() { 
    docker run -d \
        -v $(pwd)/data:/data:ro \
        -v $(pwd)/reference:/pipeline/reference:ro \
        -v /mnt/data/results:/pipeline/results:rw \
        -e PARALLEL_JOBS=8 \
        -e THREADS_PER_JOB=4 \
        -e ENABLE_ALIGNMENT_MODE=true \
        -e ALIGNMENT_MODE=adaptive \
        -e SUBSPECIES_REF=castaneus \
        -e ENABLE_SUBSPECIES_DETECTION=false \
        -e CALL_CONSENSUS=1 \
        -e MARKDUP=1 \
        -e FAST_PATH_ONLY=1 \
        -e MIN_FREE_GB=30 \
        -e MAX_RETRIES=3 \
        mito-pipeline-aws process "$1"; 
}; _mito_run_cas_file'

alias mito-run-dom-file='function _mito_run_dom_file() { 
    docker run -d \
        -v $(pwd)/data:/data:ro \
        -v $(pwd)/reference:/pipeline/reference:ro \
        -v /mnt/data/results:/pipeline/results:rw \
        -e PARALLEL_JOBS=8 \
        -e THREADS_PER_JOB=4 \
        -e ENABLE_ALIGNMENT_MODE=true \
        -e ALIGNMENT_MODE=adaptive \
        -e SUBSPECIES_REF=domesticus \
        -e ENABLE_SUBSPECIES_DETECTION=false \
        -e CALL_CONSENSUS=1 \
        -e MARKDUP=1 \
        -e FAST_PATH_ONLY=1 \
        -e MIN_FREE_GB=30 \
        -e MAX_RETRIES=3 \
        mito-pipeline-aws process "$1"; 
}; _mito_run_dom_file'

echo "Enhanced Mito Pipeline aliases loaded! Available commands:"
echo ""
echo "  BASIC COMMANDS:"
echo "  mito-run           - Default settings (PARALLEL_JOBS=8, THREADS_PER_JOB=4, consensus enabled)"
echo "  mito-run-file FILE - Run with custom input file"
echo "  mito-interactive   - Interactive mode with enhanced settings"
echo "  mito-run-fast      - Fast path only mode (no FASTQ fallback)"
echo ""
echo "  PERFORMANCE MODES:"
echo "  mito-run-high      - High-performance mode (4 jobs × 8 threads, consensus, 50GB min)"
echo "  mito-run-conservative - Conservative mode (2 jobs × 2 threads, no consensus, 20GB min)"
echo "  mito-run-debug     - Debug mode (single job, interactive, minimal resources)"
echo ""
echo "  SUBSPECIES-SPECIFIC COMMANDS:"
echo "  mito-run-mus       - M.m.musculus reference (laboratory strain)"
echo "  mito-run-cas       - M.m.castaneus reference (Southeast Asian)"
echo "  mito-run-dom       - M.m.domesticus reference (Western European)"
echo "  mito-run-mus-file  - Run musculus with custom input file"
echo "  mito-run-cas-file  - Run castaneus with custom input file"
echo "  mito-run-dom-file  - Run domesticus with custom input file"
echo ""
echo "  MONITORING COMMANDS:"
echo "  mito-logs          - Show logs from last container"
echo "  mito-status        - Show running containers"
echo "  mito-stop          - Stop all mito containers"
echo "  mito-results       - List results directory"
echo "  mito-fasta         - List FASTA output files"
echo "  mito-bam           - List BAM output files"
echo "  mito-cache         - List SRA cache contents"
echo "  mito-temp          - List temporary files"
echo ""
echo "  CLEANUP COMMANDS:"
echo "  mito-clean         - Clean results directory (with confirmation)"
echo "  mito-clean-force   - Force clean results directory (no confirmation)"
echo "  mito-clean-old     - Clean old results (>7 days)"
echo "  mito-update-scripts- Update scripts folder only (no-cache rebuild)"
echo ""
echo "  ENHANCED FEATURES:"
echo "  • Reference mounting: $(pwd)/reference mounted to /pipeline/reference"
echo "  • Consensus calling: Enabled by default (CALL_CONSENSUS=1)"
echo "  • Duplicate marking: Enabled by default (MARKDUP=1)"
echo "  • Retry logic: 3 attempts with exponential backoff"
echo "  • Disk monitoring: 30GB minimum free space by default"
echo "  • Robust workers: Per-job temp directories with cleanup"
echo "  • SRA toolkit temp: All temp files directed to mounted volume"
echo ""
echo "Your default command: mito-run (now with enhanced reliability and consensus calling)"
echo "For subspecies analysis: mito-run-mus, mito-run-cas, or mito-run-dom"
echo "For performance tuning: mito-run-high, mito-run-conservative, or mito-run-debug"
