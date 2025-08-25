# Production Setup - Default Mito Pipeline Configuration

This document shows how to make your preferred Docker command the default for running the mito-pipeline-aws container.

## Your Current Command
```bash
docker run -d -v $(pwd)/data:/data -v /mnt/data/results:/pipeline/results:rw -e PARALLEL_JOBS=8 -e THREADS_PER_JOB=1 mito-pipeline-aws process /data/accession_lst.txt
```

## 🚀 Option 1: Docker Compose (Recommended)

### Quick Start
```bash
cd deployment/docker
docker-compose -f docker-compose.production.yml up mito-pipeline
```

### Features
- ✅ Your exact settings as defaults
- ✅ Easy to modify configuration
- ✅ Resource limits included
- ✅ Detached mode by default

### Usage Examples
```bash
# Run with your defaults
docker-compose -f docker-compose.production.yml up mito-pipeline

# Headless mode with auto-upload
docker-compose -f docker-compose.production.yml --profile headless up mito-headless

# Override environment variables
PARALLEL_JOBS=16 docker-compose -f docker-compose.production.yml up mito-pipeline
```

## 🛠️ Option 2: Shell Script Wrapper (Most Flexible)

### Setup
```bash
cd deployment/docker
chmod +x run-mito-pipeline.sh
```

### Usage
```bash
# Your default command is now just:
./run-mito-pipeline.sh

# With custom input file:
./run-mito-pipeline.sh /data/my_samples.txt

# Interactive mode:
./run-mito-pipeline.sh --interactive

# Different parallel settings:
./run-mito-pipeline.sh -j 16 -t 2
```

### Features
- ✅ Command-line options
- ✅ Help documentation  
- ✅ Environment variable support
- ✅ Flexible configuration

## ⚡ Option 3: Shell Aliases (Fastest)

### Setup
```bash
# Load aliases (add to your ~/.bashrc or ~/.zshrc)
source deployment/docker/mito-aliases.sh
```

### Usage
```bash
# Your default command becomes:
mito-run

# With custom file:
mito-run-file /data/my_samples.txt

# Interactive mode:
mito-interactive

# Fast alignment-free mode:
mito-run-fast

# Monitor progress:
mito-logs

# Check results:
mito-fasta
```

### Features
- ✅ Shortest commands
- ✅ Multiple variations
- ✅ Utility aliases included
- ✅ Immediate availability

## 📋 Option 4: Environment File

### Setup
```bash
cd deployment/docker
# Edit env.production with your settings
docker run --env-file env.production -d -v $(pwd)/data:/data -v /mnt/data/results:/pipeline/results:rw mito-pipeline-aws process /data/accession_lst.txt
```

## 🎯 Recommended Setup

For the best experience, use **Option 2 (Shell Script)** + **Option 3 (Aliases)**:

### 1. Set up the wrapper script:
```bash
cd deployment/docker
chmod +x run-mito-pipeline.sh
```

### 2. Add aliases to your shell profile:
```bash
# Add to ~/.bashrc or ~/.zshrc
echo 'source /path/to/rodent_mt_seq/deployment/docker/mito-aliases.sh' >> ~/.bashrc
```

### 3. Use simple commands:
```bash
# Your complex command becomes:
mito-run

# Check results:
mito-fasta

# Monitor progress:
mito-logs
```

## 🔧 Customization

### Change Default Settings
Edit any of these files to modify defaults:
- `docker-compose.production.yml` - Docker Compose settings
- `run-mito-pipeline.sh` - Script defaults
- `mito-aliases.sh` - Alias configurations
- `env.production` - Environment variables

### Common Customizations
```bash
# Different parallel settings
PARALLEL_JOBS=16 THREADS_PER_JOB=2

# Different data location
DATA_DIR=/my/data/location

# Auto-upload to Google Drive
AUTO_UPLOAD_GDRIVE=true

# Use specific subspecies
SUBSPECIES_REF=castaneus
```

## 📊 Performance Settings

Your current settings (`PARALLEL_JOBS=8`, `THREADS_PER_JOB=1`) are optimized for:
- ✅ **Maximum sample throughput**
- ✅ **I/O intensive workloads** 
- ✅ **Container resource efficiency**

Alternative settings:
```bash
# CPU intensive (fewer samples, more threads each)
PARALLEL_JOBS=4 THREADS_PER_JOB=4

# Memory constrained systems
PARALLEL_JOBS=4 THREADS_PER_JOB=1

# High-end systems
PARALLEL_JOBS=16 THREADS_PER_JOB=2
```

## 🗂️ File Locations

With your setup:
- **Input**: `$(pwd)/data/accession_lst.txt`
- **Output**: `/mnt/data/results/mito_fasta/*.fasta`
- **Logs**: `/mnt/data/results/processing_*.log`

## 🚨 Troubleshooting

### Check container status:
```bash
docker ps | grep mito-pipeline
```

### View logs:
```bash
docker logs $(docker ps -l -q)
```

### Monitor resources:
```bash
docker stats $(docker ps -q --filter "ancestor=mito-pipeline-aws")
```

### Clean up:
```bash
# Stop all mito containers
docker stop $(docker ps -q --filter "ancestor=mito-pipeline-aws")

# Remove stopped containers
docker container prune
```

Your long Docker command is now simplified to just: **`mito-run`** 🎉
