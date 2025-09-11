# Minimal Dockerfile for Validated MT Pipeline
# Based on the working run_background.sh pipeline
# 
# Build: docker build -t mito-pipeline .
# Run: docker run --rm -v $(pwd)/data:/pipeline/data -v $(pwd)/results:/pipeline/results mito-pipeline

FROM ghcr.io/mamba-org/micromamba:latest

# Metadata
LABEL maintainer="Bioinformatics Team"
LABEL description="Minimal Mitochondrial Sequence Extraction Pipeline"
LABEL version="1.0-minimal"

USER root

# Install minimal system dependencies
RUN apt-get update && apt-get install -y \
    curl \
    wget \
    parallel \
    bc \
    && rm -rf /var/lib/apt/lists/*

# Copy conda environment specification
COPY docker/environment.yml /tmp/environment.yml

# Switch to micromamba user and install tools
USER $MAMBA_USER
RUN micromamba install -y -n base -f /tmp/environment.yml && \
    micromamba clean --all --yes

# Verify essential tools are installed
RUN eval "$(micromamba shell hook --shell bash)" && \
    micromamba activate base && \
    samtools --version && \
    bcftools --version && \
    minimap2 --version && \
    fasterq-dump --version | head -1

# Set up environment
ENV PATH="/opt/conda/bin:$PATH"
ENV CONDA_DEFAULT_ENV=base

# Create working directories
WORKDIR /pipeline
RUN mkdir -p /pipeline/{data,results,reference,scripts,logs}

# Copy pipeline scripts from root scripts directory
COPY --chown=$MAMBA_USER:$MAMBA_USER ../scripts/mt_processor.sh /pipeline/scripts/
COPY --chown=$MAMBA_USER:$MAMBA_USER ../scripts/mt_coordinator.sh /pipeline/scripts/
COPY --chown=$MAMBA_USER:$MAMBA_USER ../scripts/mt_setup.sh /pipeline/scripts/
COPY --chown=$MAMBA_USER:$MAMBA_USER ../scripts/mt_launcher.sh /pipeline/scripts/
COPY --chown=$MAMBA_USER:$MAMBA_USER ../scripts/gdrive_upload.sh /pipeline/scripts/
COPY --chown=$MAMBA_USER:$MAMBA_USER scripts/seqGet_aws.sh /pipeline/scripts/

# Copy reference genomes from root reference directory
COPY --chown=$MAMBA_USER:$MAMBA_USER ../reference/*.fasta /pipeline/reference/
COPY --chown=$MAMBA_USER:$MAMBA_USER ../reference/*.fai /pipeline/reference/

# Make scripts executable
RUN chmod +x /pipeline/scripts/*.sh

# Configure SRA tools for container
RUN mkdir -p ~/.ncbi && \
    echo '/repository/user/main/public/root = "/tmp/sra-cache"' > ~/.ncbi/user-settings.mkfg

# Simple container initialization
RUN echo '#!/bin/bash' > /pipeline/scripts/container_init.sh && \
    echo 'eval "$(micromamba shell hook --shell bash)"' >> /pipeline/scripts/container_init.sh && \
    echo 'micromamba activate base' >> /pipeline/scripts/container_init.sh && \
    echo 'exec "$@"' >> /pipeline/scripts/container_init.sh && \
    chmod +x /pipeline/scripts/container_init.sh

# Set minimal environment variables
ENV PARALLEL_JOBS=2
ENV THREADS_PER_JOB=4
ENV SRA_DISABLE_CACHE=1
ENV NCBI_SETTINGS=""

# Simple entrypoint that activates conda and runs commands
ENTRYPOINT ["/pipeline/scripts/container_init.sh"]

# Default: show help
CMD ["/pipeline/scripts/seqGet_aws.sh", "--help"]
