# MT Pipeline - Deployment Tools

## 🎯 Complete Deployment Solution

This directory contains deployment tools for the mitochondrial sequence extraction pipeline, supporting both **Docker containerization** and **AWS EC2 cloud deployment**. Built on the validated `mt_launcher.sh` approach, optimized for subspecies-specific processing.

## 🚀 Quick Start

Choose your deployment method:

### Option A: Docker Deployment (Local/Server)

1. **Build Container**
```bash
cd deployment/
docker build -t mito-pipeline .
```

2. **Load Convenient Aliases**
```bash
source docker/mito-aliases.sh
```

3. **Process Your Data**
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

### Option B: AWS EC2 Deployment (Cloud)

1. **Configure AWS and Dependencies**
```bash
# Install dependencies
sudo apt-get install -y awscli
pip3 install boto3 pyyaml

# Configure AWS credentials
aws configure
```

2. **Set up SSH key for EC2 access**
```bash
# Ensure you have the SSH private key for your EC2 instances
chmod 600 ~/.ssh/mito_pipeline.pem
```

3. **Launch and Monitor**
```bash
# Launch instance with pipeline
./aws_deploy.sh launch \
  --template lt-0848abb6db22eebe3 \
  --srr-list ../scripts/srrs.txt \
  --reference ../reference/reference_mt.fasta

# Monitor progress
./monitor_pipeline.sh monitor i-1234567890abcdef0

# Download results
./monitor_pipeline.sh download i-1234567890abcdef0 --output ./results/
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
├── aws_deploy.sh               # Main AWS deployment script
├── aws_launcher.py             # Python AWS launcher
├── monitor_pipeline.sh         # Real-time monitoring utilities
├── config.yaml                 # Configuration file
├── example_config.yaml         # Example configuration
├── test_deployment.sh          # Testing script
├── DEPLOYMENT_SUMMARY.md       # Update summary
├── README.md                   # This file (comprehensive guide)
└── docker/
    ├── Dockerfile              # Container definition (uses ../scripts/ & ../reference/)
    ├── docker-compose.yml      # Simple deployment config
    ├── mito-aliases.sh         # Convenient aliases
    ├── environment.yml         # Conda dependencies
    └── README.md               # Docker-specific docs

# Root directories used by deployment tools:
../reference/                   # Reference FASTA files (shared)
├── reference_mt.fasta          # Default reference
├── NC_010339.1 M.m.musculus.fasta    # Musculus subspecies
├── NC_012387.1 M.m.castaneus.fasta   # Castaneus subspecies
└── NC_006914.1 M.m.domesticus.fasta  # Domesticus subspecies

../scripts/                     # Pipeline scripts (shared)
├── mt_launcher.sh           # Main background runner
├── mt_setup.sh            # Batch runner wrapper
├── mt_coordinator.sh                # Parallel batch processor
├── mt_processor.sh             # Core pipeline
├── gdrive_upload.sh           # Google Drive upload
└── srrs.txt                   # Example SRR list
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
- **Validated components**: Based on proven `mt_launcher.sh` pipeline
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

# AWS EC2 Deployment Guide

## 🚀 AWS Features

- **EC2 Launch Template Integration**: Launch instances using your existing EC2 launch templates
- **Configurable Parallelization**: Set number of parallel jobs and threads per job  
- **Multiple Reference Support**: Choose from subspecies-specific references [[memory:6749917]]
- **Real-time Monitoring**: Monitor pipeline progress with SSH-based monitoring
- **Automatic Result Upload**: Integration with Google Drive upload
- **Cost Estimation**: Get cost estimates before launching instances
- **Batch Management**: Handle multiple concurrent pipeline runs

## 📋 AWS Prerequisites

### 1. EC2 Launch Template
Ensure you have a launch template configured with:
- Appropriate instance type (e.g., m7gd.2xlarge)
- Security group with SSH access
- Key pair for SSH access
- User data for basic setup (optional)

### 2. AWS Permissions
Your AWS user/role needs permissions for:
- EC2 instance management (launch, terminate, describe)
- S3 access (optional, for file transfer)
- VPC and security group access

## ⚙️ AWS Configuration

Edit `config.yaml` to customize your deployment settings:

```yaml
# AWS Configuration
aws_region: us-east-1
instance_type: m7gd.2xlarge
key_pair: mito_pipeline
security_group: sg-0c7bb0118b487cb09

# Pipeline Configuration
pipeline:
  parallel_jobs: 2          # Number of samples processed simultaneously
  threads_per_job: 4        # CPU threads per sample
  enable_gdrive: true       # Enable Google Drive upload
  auto_upload_gdrive: true  # Auto-upload results

# Reference Files (subspecies-specific)
references:
  musculus:
    file: ../reference/NC_010339.1 M.m.musculus.fasta
    description: "Laboratory mouse (M.m.musculus)"
  castaneus:
    file: ../reference/NC_012387.1 M.m.castaneus.fasta  
    description: "Southeast Asian house mouse (M.m.castaneus)"
  domesticus:
    file: ../reference/NC_006914.1 M.m.domesticus.fasta
    description: "Western European house mouse (M.m.domesticus)"
```

## 🎯 AWS Usage Examples

### Basic AWS Deployment

```bash
# List available launch templates
./aws_deploy.sh templates

# Launch instance with basic configuration
./aws_deploy.sh launch \
  --template lt-0848abb6db22eebe3 \
  --srr-list ../scripts/srrs.txt \
  --reference ../reference/reference_mt.fasta
```

### Advanced AWS Usage

#### Custom Parallelization
```bash
# High-throughput configuration (more jobs, fewer threads each)
./aws_deploy.sh launch \
  --template lt-0848abb6db22eebe3 \
  --srr-list ../scripts/large_batch.txt \
  --reference ../reference/reference_mt.fasta \
  --jobs 4 --threads 2

# High-performance configuration (fewer jobs, more threads each)  
./aws_deploy.sh launch \
  --template lt-0848abb6db22eebe3 \
  --srr-list ../scripts/small_batch.txt \
  --reference ../reference/reference_mt.fasta \
  --jobs 1 --threads 6
```

#### Subspecies-Specific Processing
```bash
# Process M.m.musculus samples
./aws_deploy.sh launch \
  --template lt-0848abb6db22eebe3 \
  --srr-list ../scripts/musculus_srrs.txt \
  --reference ../reference/NC_010339.1\ M.m.musculus.fasta

# Process M.m.castaneus samples
./aws_deploy.sh launch \
  --template lt-0848abb6db22eebe3 \
  --srr-list ../scripts/castaneus_srrs.txt \
  --reference ../reference/NC_012387.1\ M.m.castaneus.fasta
```

## 📊 AWS Monitoring and Management

### Real-time Monitoring
```bash
# Monitor with live updates every 30 seconds
./monitor_pipeline.sh monitor i-1234567890abcdef0

# Stream logs in real-time
./monitor_pipeline.sh stream i-1234567890abcdef0
```

### Instance Management
```bash
# List all running MT pipeline instances
./aws_deploy.sh monitor

# Get instance status
./monitor_pipeline.sh status i-1234567890abcdef0

# Terminate instance
./aws_deploy.sh terminate i-1234567890abcdef0
```

### Result Management
```bash
# Download all results
./monitor_pipeline.sh download i-1234567890abcdef0 --output ./results/

# Download to specific directory
./monitor_pipeline.sh download i-1234567890abcdef0 --output /path/to/results/
```

## 🔧 AWS Configuration Options

### Pipeline Parameters

| Parameter | Default | Description |
|-----------|---------|-------------|
| `parallel_jobs` | 2 | Number of samples processed simultaneously |
| `threads_per_job` | 4 | CPU threads allocated per sample |
| `enable_gdrive` | true | Enable Google Drive upload |
| `auto_upload_gdrive` | true | Upload automatically without prompting |
| `cleanup_bams` | true | Remove BAM files after processing |

### Auto-scaling Configuration

The tool can automatically adjust parallelization based on workload size:

```yaml
pipeline:
  auto_scale_jobs: true
  small_batch_threshold: 10    # Use fewer jobs, more threads
  large_batch_threshold: 50    # Use more jobs, fewer threads
```

### Resource Optimization

For different instance types:

| Instance Type | Recommended Config | Use Case |
|---------------|-------------------|----------|
| m7gd.2xlarge (8 vCPU) | 2 jobs × 4 threads | Standard processing |
| m7gd.4xlarge (16 vCPU) | 4 jobs × 4 threads | Large batches |
| m7gd.8xlarge (32 vCPU) | 8 jobs × 4 threads | High throughput |

## 💰 Cost Management

### Cost Estimation
The tool provides cost estimates before launching:
```bash
# Shows estimated runtime and cost
./aws_deploy.sh launch --template lt-0848abb6db22eebe3 --srr-list ../scripts/srrs.txt --reference ../reference/reference_mt.fasta
```

### Cost Optimization Tips
1. **Right-size instances**: Use smaller instances for small batches
2. **Terminate when done**: Enable auto-termination in config
3. **Monitor progress**: Use monitoring tools to track efficiency
4. **Batch processing**: Process multiple samples together for better resource utilization

## 🐛 AWS Troubleshooting

### Common Issues

#### 1. Instance Launch Fails
```bash
# Check AWS credentials
aws sts get-caller-identity

# Verify launch template exists
./aws_deploy.sh templates

# Check template details
./aws_deploy.sh details lt-0848abb6db22eebe3
```

#### 2. SSH Connection Issues
```bash
# Verify SSH key permissions
chmod 600 ~/.ssh/mito_pipeline.pem

# Check security group allows SSH (port 22)
aws ec2 describe-security-groups --group-ids sg-0c7bb0118b487cb09

# Test SSH connectivity
./monitor_pipeline.sh status i-1234567890abcdef0
```

#### 3. Pipeline Not Starting
```bash
# Check instance initialization logs
./monitor_pipeline.sh stream i-1234567890abcdef0

# Monitor instance status
./monitor_pipeline.sh monitor i-1234567890abcdef0
```

#### 4. Out of Space Errors
- Use instances with NVMe storage (e.g., m7gd.2xlarge)
- Enable BAM cleanup in configuration
- Reduce parallel jobs for large samples

### Debug Mode
Enable debug logging:
```bash
export AWS_LAUNCHER_DEBUG=1
./aws_deploy.sh launch --template lt-0848abb6db22eebe3 --srr-list ../scripts/srrs.txt --reference ../reference/reference_mt.fasta
```

## 🔍 AWS Monitoring Dashboard

The monitoring tool provides a real-time dashboard showing:
- Instance status and resource usage
- Pipeline progress (samples completed/total)
- Current processing status
- Resource utilization (CPU, memory, disk)
- Recent log activity

Example monitoring output:
```
=== MT Pipeline Instance Monitor ===
Instance: i-1234567890abcdef0
Time: 2025-09-09 15:30:45

Instance Details:
  State: running
  Type: m7gd.2xlarge
  Public IP: 54.123.45.67
  Launch Time: 2025-09-09 15:15:23
  Running Time: 0h 15m

Pipeline Status:
  Status: 🔄 RUNNING
  Current Sample: DRR271604
  Progress: 2/4 samples (50%)
  Progress: [███████████████░░░░░░░░░░░░░░░] 50%

Resource Usage:
  CPU: 85.2%
  Memory: 45.8%
  Disk: 23.1%
```

## 📚 Advanced AWS Features

### S3 Integration
Configure S3 bucket for file transfer:
```yaml
storage:
  s3_bucket: my-mt-pipeline-bucket
```

### Custom Initialization
Add custom commands to instance setup:
```yaml
advanced:
  init_commands:
    - "apt-get update && apt-get install -y htop"
    - "mkdir -p /custom/path"
```

### Notification Integration
Set up notifications (requires AWS SES):
```yaml
monitoring:
  send_notifications: true
  notification_email: user@example.com
```

---

## 📁 File Structure

### Input Files

#### SRR List Format (`srrs.txt`)
```
# Comments start with #
# One SRR accession per line

DRR271603
DRR271604  
DRR271605
DRR271606

# Additional samples
# DRR271607
# DRR271608
```

#### Reference Files
Reference FASTA files are located in the root `../reference/` directory:
- `reference_mt.fasta` - Default reference
- `NC_010339.1 M.m.musculus.fasta` - M.m.musculus
- `NC_012387.1 M.m.castaneus.fasta` - M.m.castaneus  
- `NC_006914.1 M.m.domesticus.fasta` - M.m.domesticus

### Output Structure
```
results/
├── consensus/              # Consensus FASTA sequences
│   ├── DRR271603.consensus.fa
│   └── DRR271604.consensus.fa
├── vcf/                    # Variant calling results
│   ├── DRR271603.variants.vcf.gz
│   └── DRR271604.variants.vcf.gz
├── logs/                   # Processing logs
│   ├── DRR271603.log
│   └── DRR271604.log
├── run_summary.tsv         # Batch processing summary
├── DRR271603.depth.tsv     # Depth analysis
├── DRR271604.depth.tsv
└── completion_summary.txt  # Final processing summary
```

---

**This comprehensive deployment solution provides subspecies-specific mitochondrial sequence extraction with both local Docker and cloud AWS deployment options for optimal performance and flexibility.**