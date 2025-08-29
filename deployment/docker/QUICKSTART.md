# 🚀 Quick Start Guide - Mito Pipeline AWS with Google Drive

## Prerequisites
- Docker & Docker Compose
- Google Drive OAuth credentials
- SRR list file

## ⚡ 3-Step Setup

### 1. Build Container
```bash
cd deployment/docker
./build.sh
```

### 2. Configure Google Drive
```bash
# Create config directory
mkdir -p config/tokens

# Copy OAuth credentials
cp /path/to/your/client_secret.json config/client_secret.json

# Set up environment
cp env.example .env
nano .env  # Edit GDRIVE_PARENT_FOLDER and GDRIVE_SHARED_DRIVE
```

### 3. Run Pipeline
```bash
# Place your SRR list in data/
echo "SRR13735269" > data/srr_list.txt

# Run pipeline with Google Drive upload
docker-compose up mito-pipeline
```

## 📋 Common Commands

### First-Time OAuth Setup
```bash
# Interactive mode for authentication
docker-compose run mito-pipeline bash
/pipeline/scripts/upload_to_gdrive.sh --help
```

### Manual Upload Test
```bash
# Test upload with specific folder
docker-compose run mito-pipeline \
  /pipeline/scripts/upload_to_gdrive.sh /pipeline/results/mito_fasta \
  --parent "1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5" \
  --shared-drive
```

### Custom Configuration
```bash
# Override environment variables
GDRIVE_PARENT_FOLDER="your_folder_id" \
GDRIVE_SHARED_DRIVE=true \
PARALLEL_JOBS=8 \
docker-compose up mito-pipeline
```

### Debugging
```bash
# Shell access
docker-compose run mito-pipeline bash

# Check logs
docker-compose logs mito-pipeline

# Test components
docker-compose run mito-pipeline samtools --version
docker-compose run mito-pipeline /pipeline/scripts/utilities/test_gdrive_integration.sh
```

## 🎯 Expected Output

### Pipeline Results
```
/mnt/data/results/mito_fasta/
├── SRR13735269_mito_sequences.fasta
├── SRR13735268_mito_sequences.fasta
└── upload_summary_20241223_143052.txt
```

### Google Drive Upload
- Files uploaded directly to your specified folder
- No timestamped subfolders
- Automatic summary file included

## 🔧 Troubleshooting

| Issue | Solution |
|-------|----------|
| Permission denied | `chmod 644 config/client_secret.json` |
| OAuth failed | Delete `config/tokens/*` and re-authenticate |
| No files found | Check `/mnt/data/results/mito_fasta/` exists |
| Shared Drive error | Set `GDRIVE_SHARED_DRIVE=true` |

## 📁 Required Files Structure
```
deployment/docker/
├── config/
│   ├── client_secret.json    # Your OAuth credentials
│   └── tokens/              # Token cache (auto-created)
├── data/
│   └── srr_list.txt         # Your SRR accessions
├── results/                 # Pipeline output (auto-created)
└── .env                     # Your configuration
```
