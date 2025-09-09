#!/usr/bin/env bash
# Concise Mito Pipeline Shell Aliases
# Based on the validated run_background.sh approach

# Default run with /mnt/data mounting for data and cache
alias mito-run='docker run -d \
    -v /mnt/data:/mnt/data:rw \
    -v $(pwd)/data:/pipeline/data:ro \
    -v /mnt/data/mt_results:/pipeline/results:rw \
    -e PARALLEL_JOBS=2 \
    -e THREADS_PER_JOB=4 \
    mito-pipeline \
    /pipeline/scripts/seqGet_aws.sh /pipeline/data/accessions.txt --background'

# Run with custom input file
alias mito-run-file='function _mito_run_file() { 
    docker run -d \
        -v /mnt/data:/mnt/data:rw \
        -v $(pwd)/data:/pipeline/data:ro \
        -v /mnt/data/mt_results:/pipeline/results:rw \
        -e PARALLEL_JOBS=2 \
        -e THREADS_PER_JOB=4 \
        mito-pipeline \
        /pipeline/scripts/seqGet_aws.sh "/pipeline/data/$1" --background; 
}; _mito_run_file'

# Run with M.m.musculus subspecies reference
alias mito-run-mus='function _mito_run_mus() {
    local input_file="${1:-accessions.txt}"
    docker run -d \
        -v /mnt/data:/mnt/data:rw \
        -v $(pwd)/data:/pipeline/data:ro \
        -v /mnt/data/mt_results:/pipeline/results:rw \
        -e PARALLEL_JOBS=2 \
        -e THREADS_PER_JOB=4 \
        mito-pipeline \
        /pipeline/scripts/seqGet_aws.sh "/pipeline/data/$input_file" "/pipeline/reference/NC_010339.1 M.m.musculus.fasta" --background
}; _mito_run_mus'

# Run with M.m.castaneus subspecies reference
alias mito-run-cas='function _mito_run_cas() {
    local input_file="${1:-accessions.txt}"
    docker run -d \
        -v /mnt/data:/mnt/data:rw \
        -v $(pwd)/data:/pipeline/data:ro \
        -v /mnt/data/mt_results:/pipeline/results:rw \
        -e PARALLEL_JOBS=2 \
        -e THREADS_PER_JOB=4 \
        mito-pipeline \
        /pipeline/scripts/seqGet_aws.sh "/pipeline/data/$input_file" "/pipeline/reference/NC_012387.1 M.m.castaneus.fasta" --background
}; _mito_run_cas'

# Run with M.m.domesticus subspecies reference
alias mito-run-dom='function _mito_run_dom() {
    local input_file="${1:-accessions.txt}"
    docker run -d \
        -v /mnt/data:/mnt/data:rw \
        -v $(pwd)/data:/pipeline/data:ro \
        -v /mnt/data/mt_results:/pipeline/results:rw \
        -e PARALLEL_JOBS=2 \
        -e THREADS_PER_JOB=4 \
        mito-pipeline \
        /pipeline/scripts/seqGet_aws.sh "/pipeline/data/$input_file" "/pipeline/reference/NC_006914.1 M.m.domesticus.fasta" --background
}; _mito_run_dom'

# Monitor last container logs
alias mito-logs='docker logs -f $(docker ps -l -q)'

# Check running containers
alias mito-status='docker ps | grep mito-pipeline'

# Stop all mito pipeline containers
alias mito-stop='docker stop $(docker ps -q --filter "ancestor=mito-pipeline")'

# Show results directory
alias mito-results='ls -la /mnt/data/mt_results/'

# Show consensus FASTA files
alias mito-consensus='ls -la /mnt/data/mt_results/consensus/'

# Build container
alias mito-build='docker build -t mito-pipeline .'

echo "Mito Pipeline aliases loaded! Available commands:"
echo ""
echo "  PROCESSING COMMANDS:"
echo "  mito-run              - Default run with /mnt/data mounting"
echo "  mito-run-file FILE    - Run with custom input file"
echo "  mito-run-mus [FILE]   - Run with M.m.musculus reference"
echo "  mito-run-cas [FILE]   - Run with M.m.castaneus reference"  
echo "  mito-run-dom [FILE]   - Run with M.m.domesticus reference"
echo ""
echo "  MONITORING COMMANDS:"
echo "  mito-logs             - Show logs from last container"
echo "  mito-status           - Show running containers"
echo "  mito-stop             - Stop all mito containers"
echo ""
echo "  RESULTS COMMANDS:"
echo "  mito-results          - List results directory"
echo "  mito-consensus        - List consensus FASTA files"
echo ""
echo "  BUILD COMMANDS:"
echo "  mito-build            - Build container"
echo ""
echo "SUBSPECIES REFERENCES:"
echo "  • mito-run-mus: NC_010339.1 M.m.musculus (laboratory mouse)"
echo "  • mito-run-cas: NC_012387.1 M.m.castaneus (Southeast Asian)"
echo "  • mito-run-dom: NC_006914.1 M.m.domesticus (Western European)"
echo ""
echo "FEATURES:"
echo "  • /mnt/data mounted for data and SRA cache"
echo "  • Background processing with logging"
echo "  • Subspecies-specific references"
echo "  • Results stored in /mnt/data/mt_results/"
echo ""
echo "USAGE EXAMPLES:"
echo "  mito-run                    # Default run"
echo "  mito-run-file srrs.txt      # Custom file"
echo "  mito-run-mus                # M.m.musculus subspecies"
echo "  mito-run-cas cas_list.txt   # M.m.castaneus with custom file"
echo ""