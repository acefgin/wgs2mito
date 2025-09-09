# MT Pipeline - Container Deployment

## 🎯 Validated Pipeline for Container Deployment

This directory contains a **streamlined version** of the mitochondrial sequence extraction pipeline based on the **validated** `run_background.sh` approach, optimized for subspecies-specific processing.

## 🚀 Quick Start

### 1. Build Container
```bash
cd deployment/
docker build -t mito-pipeline .
```

### 2. Load Convenient Aliases
```bash
source docker/mito-aliases.sh
```

### 3. Process Your Data
```bash
# Default processing
mito-run

# Custom file
mito-run-file srrs.txt

# Subspecies-specific processing
mito-run-mus                    # M.m.musculus (laboratory mouse)
mito-run-cas cas_list.txt       # M.m.castaneus (Southeast Asian)
mito-run-dom domesticus.txt     # M.m.domesticus (Western European)
```

## 🧬 Subspecies Support

The pipeline includes subspecies-specific references for accurate processing:

| Command | Reference | Subspecies | Description |
|---------|-----------|------------|-------------|
| `mito-run-mus` | NC_010339.1 | M.m.musculus | Laboratory mouse |
| `mito-run-cas` | NC_012387.1 | M.m.castaneus | Southeast Asian house mouse |
| `mito-run-dom` | NC_006914.1 | M.m.domesticus | Western European house mouse |

## 📁 Directory Structure

```
deployment/
├── docker/
│   ├── Dockerfile              # Streamlined container
│   ├── docker-compose.yml      # Simple deployment config
│   ├── mito-aliases.sh         # Convenient aliases
│   ├── environment.yml         # Conda dependencies
│   └── README.md               # Docker-specific docs
├── scripts/
│   ├── seqGet_aws.sh           # Main container pipeline
│   ├── mt_pipeline.sh          # Core processing (validated)
│   ├── mt_batch.sh             # Parallel batching (validated)
│   └── upload_to_gdrive.sh     # Google Drive upload
├── reference/
│   ├── reference_mt.fasta      # Default reference
│   ├── NC_010339.1 M.m.musculus.fasta    # Musculus subspecies
│   ├── NC_012387.1 M.m.castaneus.fasta   # Castaneus subspecies
│   └── NC_006914.1 M.m.domesticus.fasta  # Domesticus subspecies
└── README.md                   # This file
```

## 💾 Storage Configuration

All data is optimized for `/mnt/data` high-speed storage:

- **Input data**: `$(pwd)/data/` → `/pipeline/data/` (read-only)
- **Results**: `/mnt/data/mt_results/` (persistent)
- **Cache & temp**: `/mnt/data/` (high-performance NVMe)

## 🎯 Available Commands

### Processing Commands
- **`mito-run`** - Default run with /mnt/data mounting
- **`mito-run-file FILE`** - Run with custom input file
- **`mito-run-mus [FILE]`** - M.m.musculus subspecies
- **`mito-run-cas [FILE]`** - M.m.castaneus subspecies  
- **`mito-run-dom [FILE]`** - M.m.domesticus subspecies

### Monitoring Commands
- **`mito-logs`** - Show logs from last container
- **`mito-status`** - Show running containers
- **`mito-stop`** - Stop all mito containers

### Results Commands
- **`mito-results`** - List results directory (`/mnt/data/mt_results/`)
- **`mito-consensus`** - List consensus FASTA files

### Build Commands
- **`mito-build`** - Build container

## 🔧 Manual Usage (Without Aliases)

### Basic Processing
```bash
# Build container
docker build -t mito-pipeline .

# Run with default reference
docker run -d \
  -v /mnt/data:/mnt/data:rw \
  -v $(pwd)/data:/pipeline/data:ro \
  -v /mnt/data/mt_results:/pipeline/results:rw \
  mito-pipeline \
  /pipeline/scripts/seqGet_aws.sh /pipeline/data/accessions.txt --background

# Run with subspecies reference
docker run -d \
  -v /mnt/data:/mnt/data:rw \
  -v $(pwd)/data:/pipeline/data:ro \
  -v /mnt/data/mt_results:/pipeline/results:rw \
  mito-pipeline \
  /pipeline/scripts/seqGet_aws.sh /pipeline/data/srrs.txt "/pipeline/reference/NC_010339.1 M.m.musculus.fasta" --background
```

### Docker Compose
```bash
# Standard processing
docker-compose run --rm mito-pipeline accessions.txt

# High performance mode
docker-compose run --rm mito-pipeline-batch accessions.txt

# Conservative mode (low resources)
docker-compose run --rm mito-pipeline-conservative accessions.txt
```

## 📊 Results Structure

All results are stored in `/mnt/data/mt_results/`:

```
/mnt/data/mt_results/
├── consensus/              # Final consensus FASTA files
├── vcf/                    # Variant calling files
├── logs/                   # Processing logs
├── *.depth.tsv            # Depth analysis files
└── run_summary.tsv        # Batch processing summary
```

## ⚙️ Environment Variables

```bash
# Processing configuration (defaults are optimal)
PARALLEL_JOBS=2             # Number of parallel jobs
THREADS_PER_JOB=4           # Threads per job

# Optional Google Drive upload
ENABLE_GDRIVE=true          # Enable upload
AUTO_UPLOAD=true            # Auto-upload without prompting
```

## 🎯 Core Features

- ✅ **Subspecies-specific processing** with accurate references
- ✅ **Background processing** with comprehensive logging
- ✅ **High-performance storage** optimized for `/mnt/data` NVMe
- ✅ **BAM cleanup** to save storage space
- ✅ **Google Drive upload** (optional)
- ✅ **Parallel batch processing** with GNU parallel
- ✅ **Container-optimized** paths and configuration

## 💡 Usage Examples

### Basic Workflow
```bash
# 1. Load aliases
source docker/mito-aliases.sh

# 2. Build container
mito-build

# 3. Prepare data
mkdir -p data
echo -e "SRR123456\nSRR789012" > data/my_srrs.txt

# 4. Process data
mito-run-file my_srrs.txt

# 5. Monitor progress
mito-logs
mito-status

# 6. Check results
mito-results
mito-consensus
```

### Subspecies-Specific Processing
```bash
# Process with M.m.musculus reference
mito-run-mus musculus_srrs.txt

# Process with M.m.castaneus reference  
mito-run-cas castaneus_srrs.txt

# Process with M.m.domesticus reference
mito-run-dom domesticus_srrs.txt
```

### Results Access
```bash
# View all results
ls -la /mnt/data/mt_results/

# Find consensus files
find /mnt/data/mt_results/consensus/ -name "*.fasta"

# Check processing summary
cat /mnt/data/mt_results/run_summary.tsv
```

## 🔍 Key Advantages

### Performance
- **Single high-speed storage**: All operations on `/mnt/data` NVMe
- **Optimized I/O**: No cross-filesystem copies
- **Parallel processing**: Efficient resource utilization

### Simplicity
- **5 core commands**: Cover all processing scenarios
- **Clear subspecies support**: Direct reference mapping
- **Intuitive aliases**: Easy to remember and use

### Reliability
- **Validated components**: Based on proven `run_background.sh` pipeline
- **Simple architecture**: Fewer moving parts, fewer failures
- **Comprehensive logging**: Easy troubleshooting

## 🛠️ Troubleshooting

### Check Container Status
```bash
mito-status                 # Show running containers
docker ps | grep mito      # Alternative check
```

### View Logs
```bash
mito-logs                   # Latest container logs
docker logs -f CONTAINER_ID # Specific container
```

### Access Results
```bash
mito-results                # List results directory
ls -la /mnt/data/mt_results/ # Direct access
```

### Clean Up
```bash
mito-stop                   # Stop all containers
docker system prune         # Clean up stopped containers
```

---

**This streamlined pipeline provides subspecies-specific mitochondrial sequence extraction with optimal performance and simplicity.**