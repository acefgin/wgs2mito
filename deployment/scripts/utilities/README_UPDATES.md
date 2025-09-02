# AWS Environment Setup and Storage Optimization Updates

## Overview

Updated both `setup_aws_environment.sh` and `storage_optimization.sh` to properly support the `mito-run-cached` alias and containerized pipeline deployment on AWS instances.

## Key Changes Made

### 1. setup_aws_environment.sh Updates

#### Added Docker Support
- **New `install_docker()` function**: Installs Docker CE on Amazon Linux, Ubuntu, and Rocky Linux/CentOS
- **Automatic Docker service setup**: Starts and enables Docker daemon
- **User permissions**: Adds user to docker group for non-root access

#### Docker Pipeline Configuration
- **New `setup_docker_pipeline()` function**: Configures Docker environment for mito-pipeline
- **Results directory setup**: Creates `/mnt/data/results` with proper permissions (777)
- **Alias integration**: Copies and sources `mito-aliases.sh` from the deployment directory
- **Automatic bashrc integration**: Adds pipeline aliases to user's shell environment

#### Enhanced Pipeline Management
- **Container-focused approach**: Prioritizes Docker containers over conda environments
- **Fallback conda environment**: Still creates conda environment as backup (`mito_pipeline_fallback`)
- **Management scripts**: Creates comprehensive pipeline management and reference setup scripts

#### Improved Documentation
- **Updated README**: Comprehensive Docker-based pipeline documentation
- **Clear next steps**: Step-by-step instructions for container setup and usage
- **Management tools**: Helper scripts for building, running, and managing containers

### 2. storage_optimization.sh Updates

#### Extended Cache Directory Support
- **Container-specific paths**: Added `/mnt/data/results/` and `/pipeline/results/` cache locations
- **Enhanced SRA cache cleanup**: Handles both local and containerized SRA cache directories
- **Pipeline-specific temp files**: Cleans temporary files in mounted volumes

#### Docker Resource Management
- **Mito-pipeline container detection**: Specifically identifies and manages `mito-pipeline-aws` containers
- **Selective cleanup**: Option to clean mito containers while preserving the image
- **Enhanced Docker cleanup**: Improved interactive and non-interactive Docker resource cleanup

#### New Cleanup Modes
- **`--docker-only`**: Clean only Docker resources (containers, cache)
- **`--sra-only`**: Clean only SRA cache and temporary files
- **Enhanced monitoring**: Better visibility into pipeline-specific storage usage

#### Improved User Experience
- **Container-aware recommendations**: Updated recommendations for Docker-based pipeline
- **Better directory monitoring**: Includes pipeline-specific directories in usage reports
- **Selective cleanup**: More granular control over what gets cleaned

## Usage Instructions

### For AWS Instance Setup

1. **Run the setup script**:
   ```bash
   ./deployment/scripts/utilities/setup_aws_environment.sh
   ```

2. **Follow the post-setup instructions**:
   ```bash
   source ~/.bashrc
   cd ~/mitochondrial-pipeline
   # Copy the full pipeline repository to this directory
   ./manage_pipeline.sh build
   ./setup_reference.sh
   echo 'SRR13735263' > data/accession_lst.txt
   mito-run-cached
   ```

### For Storage Optimization

1. **Full cleanup** (interactive):
   ```bash
   ./deployment/scripts/utilities/storage_optimization.sh
   ```

2. **Docker-only cleanup**:
   ```bash
   ./deployment/scripts/utilities/storage_optimization.sh --docker-only
   ```

3. **SRA cache cleanup only**:
   ```bash
   ./deployment/scripts/utilities/storage_optimization.sh --sra-only
   ```

4. **Non-interactive cleanup**:
   ```bash
   ./deployment/scripts/utilities/storage_optimization.sh --yes
   ```

## Key Benefits

### For AWS Setup
- **Streamlined Docker deployment**: No need for complex conda environment setup
- **Proper container integration**: Seamless integration with `mito-run-cached` alias
- **Automated configuration**: Handles Docker installation, permissions, and pipeline setup
- **Comprehensive documentation**: Clear instructions for container-based workflow

### For Storage Optimization
- **Container-aware cleanup**: Properly handles Docker and container-specific cache locations
- **Flexible cleanup options**: Choose what to clean based on your needs
- **Pipeline-specific optimization**: Targets mitochondrial pipeline cache and temp files
- **Improved monitoring**: Better visibility into storage usage across all pipeline components

## Configuration Differences Resolved

The updates address the SRA configuration differences you observed:

- **AWS Instance (Container)**: Now properly configured for container environment with `/pipeline/results/sra_cache`
- **Local Machine**: Maintains compatibility with both container and native environments
- **Unified approach**: Both environments now use the same Docker-based pipeline approach when using `mito-run-cached`

## File Locations

- **Setup script**: `deployment/scripts/utilities/setup_aws_environment.sh`
- **Storage optimization**: `deployment/scripts/utilities/storage_optimization.sh`
- **Pipeline aliases**: `deployment/docker/mito-aliases.sh`
- **Management tools**: Created in `~/mitochondrial-pipeline/` during setup

These updates ensure consistent behavior when using `mito-run-cached` across different environments while providing better storage management and Docker integration.
