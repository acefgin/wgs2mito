# Docker Deployment for Mito Pipeline AWS

This directory contains Docker configuration files for the AWS-optimized mitochondrial sequence extraction pipeline with alignment-free and alignment-based processing modes, plus integrated Google Drive upload functionality.

## 🚀 Quick Start

### Prerequisites
- Docker and Docker Compose installed
- Google Cloud OAuth credentials (`client_secret.json`)
- SRR list file with accession numbers

### 1. Setup Configuration
```bash
# Copy environment template
cp env.example .env

# Edit configuration values
nano .env
```

### 2. Prepare Google Drive Credentials
```bash
# Create config directory
mkdir -p config/tokens

# Copy your OAuth credentials
cp /path/to/your/client_secret.json config/client_secret.json
```

### 3. Run the Pipeline
```bash
# Build and run with Google Drive upload
docker-compose up mito-pipeline

# Or run in background
docker-compose up -d mito-pipeline
```

## 📁 Directory Structure

```
deployment/docker/
├── Dockerfile              # Multi-stage container build
├── docker-compose.yml      # Service orchestration
├── env.example             # Environment configuration template
├── README.md               # This file
└── config/                 # Configuration directory (create manually)
    ├── client_secret.json  # OAuth credentials (user provided)
    └── tokens/             # Token cache directory (auto-created)
```

## 🔧 Configuration

### Environment Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `GDRIVE_PARENT_FOLDER` | `""` | Google Drive folder ID for uploads |
| `GDRIVE_SHARED_DRIVE` | `false` | Set to `true` for Shared Drive folders |
| `ENABLE_GOOGLE_DRIVE` | `true` | Enable/disable Google Drive uploads |
| `AUTO_UPLOAD_GDRIVE` | `false` | Auto-upload without user prompt |
| `PARALLEL_JOBS` | `4` | Number of parallel processing jobs |
| `THREADS_PER_JOB` | `2` | Threads per parallel job |

### Volume Mounts

| Host Path | Container Path | Purpose |
|-----------|----------------|---------|
| `./data` | `/pipeline/data` | Input SRR list files |
| `./results` | `/pipeline/results` | Pipeline output |
| `/mnt/data` | `/mnt/data` | Large data storage |
| `./config/client_secret.json` | `/pipeline/config/client_secret.json` | OAuth credentials |
| `./config/tokens` | `/pipeline/config/tokens` | Token cache |

## 🔐 Google Drive Setup

### 1. Get OAuth Credentials
1. Go to [Google Cloud Console](https://console.cloud.google.com/)
2. Create or select a project
3. Enable Google Drive API
4. Create OAuth 2.0 credentials (Desktop application)
5. Download as `client_secret.json`

### 2. Get Folder ID
From your Google Drive folder URL:
```
https://drive.google.com/drive/folders/1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5
                                        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
                                        This is your GDRIVE_PARENT_FOLDER
```

### 3. First-Time Authentication
```bash
# Run interactively for OAuth setup
docker-compose run mito-pipeline bash

# Inside container, test upload script
/pipeline/scripts/upload_to_gdrive.sh --help

# Run authentication test
/pipeline/scripts/upload_to_gdrive.sh /pipeline/results/mito_fasta \
  --parent "your_folder_id" --shared-drive
```

## 🏃‍♂️ Usage Examples

### Basic Pipeline Run
```bash
# Using docker-compose
docker-compose up mito-pipeline

# Using docker directly (default alignment mode)
docker run -it --rm \
  -v $(pwd)/data:/pipeline/data \
  -v $(pwd)/results:/pipeline/results \
  -v $(pwd)/config/client_secret.json:/pipeline/config/client_secret.json \
  -v $(pwd)/config/tokens:/pipeline/config/tokens \
  -e GDRIVE_PARENT_FOLDER="1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5" \
  -e GDRIVE_SHARED_DRIVE=true \
  mito-pipeline-aws

# Using docker with specific subspecies reference
docker run -it --rm \
  -v $(pwd)/data:/pipeline/data \
  -v $(pwd)/results:/pipeline/results \
  -v $(pwd)/config/client_secret.json:/pipeline/config/client_secret.json \
  -v $(pwd)/config/tokens:/pipeline/config/tokens \
  -e SUBSPECIES_REF=castaneus \
  -e GDRIVE_PARENT_FOLDER="1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5" \
  -e GDRIVE_SHARED_DRIVE=true \
  mito-pipeline-aws

# Using docker with legacy alignment-free mode
docker run -it --rm \
  -v $(pwd)/data:/pipeline/data \
  -v $(pwd)/results:/pipeline/results \
  -v $(pwd)/config/client_secret.json:/pipeline/config/client_secret.json \
  -v $(pwd)/config/tokens:/pipeline/config/tokens \
  -e ENABLE_ALIGNMENT_MODE=false \
  -e GDRIVE_PARENT_FOLDER="1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5" \
  -e GDRIVE_SHARED_DRIVE=true \
  mito-pipeline-aws:latest \
  /pipeline/data/srr_list.txt
```

### With Custom Configuration
```bash
# Override environment variables
GDRIVE_PARENT_FOLDER="your_folder_id" \
GDRIVE_SHARED_DRIVE=true \
PARALLEL_JOBS=8 \
docker-compose up mito-pipeline
```

### Monitoring Mode
```bash
# Start with monitoring dashboard
docker-compose --profile monitoring up

# Access monitoring at http://localhost:8080
```

### Interactive Development
```bash
# Get shell access to container
docker-compose run mito-pipeline bash

# Test individual components
/pipeline/scripts/upload_to_gdrive.sh --help
/pipeline/scripts/seqGet_aws.sh --help
```

## 🔍 Troubleshooting

### Common Issues

#### 1. Google Drive Authentication Failed
```bash
# Check OAuth credentials
cat config/client_secret.json

# Reset authentication
rm -rf config/tokens/*
docker-compose run mito-pipeline /pipeline/scripts/upload_to_gdrive.sh --help
```

#### 2. Permission Denied Errors
```bash
# Fix file permissions
chmod 644 config/client_secret.json
chmod -R 755 config/tokens/
```

#### 3. No FASTA Files Found
```bash
# Check results directory
docker-compose run mito-pipeline ls -la /pipeline/results/mito_fasta/

# Check mounted volumes
docker-compose run mito-pipeline df -h
```

#### 4. Shared Drive Access Issues
```bash
# Verify Shared Drive permissions in Google Drive
# Ensure GDRIVE_SHARED_DRIVE=true in environment
```

### Debug Mode
```bash
# Run with debug output
docker-compose run mito-pipeline bash -x /pipeline/scripts/seqGet_aws.sh /pipeline/data/srr_list.txt
```

## 📊 Performance Tuning

### Resource Allocation
```yaml
# In docker-compose.yml
deploy:
  resources:
    limits:
      memory: 16G      # Increase for large datasets
      cpus: '8.0'      # Match your system
```

### Parallel Processing
```bash
# Adjust based on your system
export PARALLEL_JOBS=8
export THREADS_PER_JOB=2
```

### Storage Optimization
```bash
# Use fast storage for temp files
-v /fast/storage:/mnt/data
```

## 🧪 Testing

### Run Integration Tests
```bash
# Test Google Drive integration
docker-compose run mito-pipeline /pipeline/scripts/utilities/test_gdrive_integration.sh

# Test pipeline components
docker-compose run mito-pipeline samtools --version
docker-compose run mito-pipeline parallel --version
```

### Validate Configuration
```bash
# Check environment
docker-compose run mito-pipeline env | grep GDRIVE

# Test OAuth flow
docker-compose run mito-pipeline /pipeline/scripts/upload_to_gdrive.sh --help
```
