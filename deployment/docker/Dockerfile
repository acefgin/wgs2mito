# Multi-stage Dockerfile for AWS-Optimized Mitochondrial Pipeline
# 
# This container includes all bioinformatics tools, AWS optimizations,
# Google Drive upload capability via OAuth, and the parallel processing 
# pipeline for high-performance deployment.
#
# Build with: docker build -t mito-pipeline-aws .
# Run with: docker run --rm -v $(pwd)/data:/data mito-pipeline-aws
#
# Google Drive setup:
# 1. Mount OAuth credentials: -v /path/to/client_secret.json:/pipeline/config/client_secret.json
# 2. Mount token cache: -v /path/to/tokens:/pipeline/config/tokens
# 3. Set environment variables: -e GDRIVE_PARENT_FOLDER="folder_id" -e GDRIVE_SHARED_DRIVE=true

# Stage 1: Build environment with all tools
FROM ghcr.io/mamba-org/micromamba:latest AS builder

USER root

# Install system dependencies
RUN apt-get update && apt-get install -y \
    curl \
    wget \
    git \
    build-essential \
    parallel \
    awscli \
    htop \
    iotop \
    tree \
    vim \
    less \
    procps \
    && rm -rf /var/lib/apt/lists/*

# Switch to micromamba user
USER $MAMBA_USER

# Create conda environment with bioinformatics tools
COPY --chown=$MAMBA_USER:$MAMBA_USER docker/environment.yml /tmp/environment.yml
RUN micromamba install -y -n base -f /tmp/environment.yml && \
    micromamba clean --all --yes

# Verify tool installation
RUN eval "$(micromamba shell hook --shell bash)" && \
    micromamba activate base && \
    samtools --version && \
    bcftools --version && \
    bwa 2>&1 | head -3 && \
    minimap2 --version && \
    parallel --version 2>/dev/null || echo "parallel installed" && \
    aws --version 2>/dev/null || echo "aws cli installed"

# Stage 2: Production image
FROM ghcr.io/mamba-org/micromamba:latest

# Metadata
LABEL maintainer="Bioinformatics Team"
LABEL description="AWS-Optimized Mitochondrial Sequence Extraction Pipeline (Alignment-Free)"
LABEL version="2.1"

USER root

# Install runtime dependencies and AWS optimizations
RUN apt-get update && apt-get install -y \
    curl \
    wget \
    parallel \
    awscli \
    htop \
    iotop \
    procps \
    bc \
    jq \
    && rm -rf /var/lib/apt/lists/*

# Install AWS CloudWatch agent (for monitoring) - architecture aware
RUN ARCH=$(dpkg --print-architecture) && \
    wget -q "https://amazoncloudwatch-agent.s3.amazonaws.com/ubuntu/${ARCH}/latest/amazon-cloudwatch-agent.deb" && \
    dpkg -i amazon-cloudwatch-agent.deb && \
    rm amazon-cloudwatch-agent.deb

# Copy conda environment from builder
COPY --from=builder /opt/conda /opt/conda

# Switch to micromamba user
USER $MAMBA_USER

# Set up environment
ENV PATH="/opt/conda/bin:$PATH"
ENV CONDA_DEFAULT_ENV=base

# Create working directories (updated for alignment-free mode)
WORKDIR /pipeline
RUN mkdir -p /pipeline/{data,results,reference,scripts,logs,config} && \
    mkdir -p /pipeline/results/{bam,mito_fasta,logs,temp}

# Copy pipeline scripts (relative paths from deployment directory)
COPY --chown=$MAMBA_USER:$MAMBA_USER scripts/seqGet_aws.sh /pipeline/scripts/
COPY --chown=$MAMBA_USER:$MAMBA_USER scripts/upload_to_gdrive.sh /pipeline/scripts/
COPY --chown=$MAMBA_USER:$MAMBA_USER scripts/utilities/container_entrypoint.sh /pipeline/scripts/
COPY --chown=$MAMBA_USER:$MAMBA_USER scripts/utilities/monitor_container.sh /pipeline/scripts/
COPY --chown=$MAMBA_USER:$MAMBA_USER scripts/utilities/benchmark_container.sh /pipeline/scripts/

# Copy modules directory
COPY --chown=$MAMBA_USER:$MAMBA_USER scripts/modules/ /pipeline/scripts/modules/

# Copy reference genome file
COPY --chown=$MAMBA_USER:$MAMBA_USER reference/reference_mt.fasta /pipeline/reference/

# Make scripts executable
RUN chmod +x /pipeline/scripts/*.sh /pipeline/scripts/modules/*.sh

# Set up container-specific optimizations
RUN echo '#!/bin/bash' > /pipeline/scripts/container_init.sh && \
    echo 'export AWS_DEFAULT_REGION=${AWS_DEFAULT_REGION:-us-east-1}' >> /pipeline/scripts/container_init.sh && \
    echo 'export PARALLEL_JOBS=${PARALLEL_JOBS:-$(nproc)}' >> /pipeline/scripts/container_init.sh && \
    echo 'export THREADS_PER_JOB=${THREADS_PER_JOB:-1}' >> /pipeline/scripts/container_init.sh && \
    echo 'export FAST_STORAGE_PATH=${FAST_STORAGE_PATH:-/pipeline/results}' >> /pipeline/scripts/container_init.sh && \
    echo 'eval "$(micromamba shell hook --shell bash)"' >> /pipeline/scripts/container_init.sh && \
    echo 'micromamba activate base' >> /pipeline/scripts/container_init.sh && \
    chmod +x /pipeline/scripts/container_init.sh

# Configure AWS SRA tools for container environment
RUN mkdir -p ~/.ncbi && \
    echo '/repository/user/main/public/root = "/tmp/sra-cache"' > ~/.ncbi/user-settings.mkfg && \
    echo '/repository/user/main/public/disabled = "true"' >> ~/.ncbi/user-settings.mkfg

# Health check
HEALTHCHECK --interval=30s --timeout=10s --start-period=5s --retries=3 \
    CMD /pipeline/scripts/container_healthcheck.sh || exit 1

# Set default environment variables
ENV PARALLEL_JOBS=4
ENV THREADS_PER_JOB=2
ENV AWS_DEFAULT_REGION=us-east-1
ENV SRA_DISABLE_CACHE=1
ENV NCBI_SETTINGS=""
ENV VDB_CONFIG_NO_USER_SETTINGS=1
ENV FAST_STORAGE_PATH="/pipeline/results"

# Google Drive upload configuration
ENV ENABLE_GOOGLE_DRIVE=true
ENV AUTO_UPLOAD_GDRIVE=false
ENV GDRIVE_SCRIPT_PATH="/pipeline/scripts/upload_to_gdrive.sh"
ENV GDRIVE_PARENT_FOLDER=""
ENV GDRIVE_SHARED_DRIVE=false

# Expose port for monitoring (if needed)
EXPOSE 8080

# Set entrypoint
ENTRYPOINT ["/pipeline/scripts/container_entrypoint.sh"]

# Default command
CMD ["help"]