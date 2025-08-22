# Rodent Mitochondrial Sequence Processing Pipeline

An intelligent, adaptive pipeline for extracting mitochondrial sequences from SRA data and generating consensus sequences, with comprehensive AWS deployment capabilities.

## 🧬 Overview

This pipeline automatically processes SRA (Sequence Read Archive) data to extract mitochondrial reads and generate consensus sequences. It uses an intelligent decision tree to choose the optimal approach based on data availability and provides multiple deployment options from local processing to cloud-scale AWS deployments.

### ✨ Key Features

- **🔍 Smart Detection**: Automatically detects if SRA alignments are available
- **🚀 Dual Strategy**: Uses `sam-dump` for aligned data or `fasterq-dump + alignment` for raw data
- **🛡️ Robust Fallback**: Automatically switches methods if one fails
- **📊 Progress Monitoring**: Real-time progress tracking with file growth monitoring
- **📝 Comprehensive Logging**: Detailed success/error logs for troubleshooting
- **☁️ AWS Optimized**: Complete AWS deployment solution with containers
- **🐳 Containerized**: Docker and AWS ECS/Fargate ready
- **⚡ Parallel Processing**: High-performance parallel execution
- **💰 Cost Optimized**: AWS cost optimization strategies included

## 📁 Project Structure

```
rodent_mt_seq/
├── README.md                    # This file - main project documentation
├── PROJECT_STRUCTURE.md         # Detailed project organization guide
│
├── scripts/                     # 🔧 Core pipeline scripts
│   ├── seqGet.sh               # Main mitochondrial pipeline
│   ├── rodent_mito_consensus_get.sh  # Simple consensus pipeline
│   ├── download_wild_mouse_bams.sh   # Wild mouse data utilities
│   └── fetch_wild_mouse_genomes.py   # Genome metadata collection
│
├── data/                        # 📊 Sample data and test files
│   ├── srr_list.txt            # Sample SRR accession list
│   ├── test_srr_list.txt       # Test dataset
│   └── wild_mouse_genomes_data.csv  # Wild mouse metadata
│
├── reference/                   # 🧬 Reference genome files
│   ├── reference_mt.fasta      # Mouse mitochondrial reference
│   └── reference_mt.fasta.fai  # FASTA index
│
├── tools/                       # 🛠️ Dependencies and configurations
│   └── requirements.txt        # Python package requirements
│
├── docs/                        # 📚 Additional documentation
│   ├── QUICK_SETUP.md          # Quick installation guide
│   └── README_wild_mouse_scraper.md  # Wild mouse tools
│
├── tests/                       # 🧪 Testing framework (future)
│   └── README.md               # Testing guidelines
│
└── deployment/                  # 🚀 Complete deployment solution
    ├── docker/                 # 🐳 Container files
    ├── aws/                    # ☁️ AWS configurations
    ├── scripts/                # 🔧 Deployment scripts
    └── docs/                   # 📖 Deployment guides
```

## 🚀 Quick Start

### **Option 1: Local Installation**
```bash
# 1. Install dependencies (see docs/QUICK_SETUP.md for details)
sudo apt install samtools bcftools bwa sra-tools parallel

# 2. Clone and setup
git clone https://github.com/your-repo/rodent_mt_seq
cd rodent_mt_seq

# 3. Run pipeline
./scripts/seqGet.sh data/test_srr.txt
```

### **Option 2: Docker interactive mode**
```bash
# 1. Build container
cd deployment/
docker build -t mito-pipeline-aws -f docker/Dockerfile .

# 2. Run pipeline in interactive mode
sudo mkdir /mnt/data/results
sudo chmod 777 /mnt/data/results
docker run --rm -it\
  -v $(pwd)/data:/data:ro \
  -v /mnt/data/results:/pipeline/results:rw \
  mito-pipeline-aws interactive

# 3. Excecute processing script
PARALLEL_JOBS=8 THREADS_PER_JOB=1  ./scripts/seqGet_aws.sh ../data/srr_list.txt
```

### **Option 2-1: Docker headless mode**
```bash
# 1. Start new jobs in headless mode
docker run -d -v $(pwd)/data:/data  -v /mnt/data/results:/pipeline/results:rw   -e PARALLEL_JOBS=8   -e THREADS_PER_JOB=1   mito-pipeline-aws process /data/srr_list.txt
```

### **Option 3: AWS Deployment**
```bash
# 1. Setup AWS environment
cd deployment/scripts
./setup_aws_environment.sh

# 2. Build and deploy
./deploy-scripts/build-and-push.sh

# 3. Deploy to ECS
aws ecs register-task-definition --cli-input-json file://../aws/aws-ecs-task-definition.json
```

## 🔄 How It Works

```
For each SRR accession:
├─ Check if SRA alignments exist
│  ├─ YES → sam-dump --aligned-region chrM/MT (fast)
│  └─ NO  → fasterq-dump + BWA/minimap2 alignment (universal)
├─ Sort and index BAM files
├─ Call variants (haploid, mitochondrial)
├─ Generate consensus FASTA
└─ Clean up temporary files
```

## 📊 Performance & Scalability

### **Local Performance**
- **Single Sample**: 5-15 minutes depending on data size
- **Batch Processing**: Parallel execution for multiple samples
- **Resource Usage**: 2-8 GB RAM, 4-16 CPU cores optimal

### **AWS Cloud Performance**
- **Container Deployment**: ECS Fargate auto-scaling
- **Parallel Processing**: Up to 20x faster with multi-container setup
- **Cost Optimization**: Spot instances for 60-70% cost savings
- **Throughput**: 30-50 samples/hour on optimized instances

## 📋 Prerequisites

### **Local Installation**
- **OS**: Linux or macOS
- **Tools**: samtools (≥1.15), bcftools (≥1.15), BWA or minimap2, SRA tools
- **Storage**: 10-50GB free space depending on dataset size
- **Memory**: 4GB minimum, 8GB+ recommended

### **AWS Deployment**
- **AWS Account**: With appropriate IAM permissions
- **Tools**: AWS CLI, Docker
- **Instance Types**: c6i.4xlarge or similar recommended
- **Storage**: EBS or EFS for persistent data

### **Container Deployment**
- **Docker**: Latest version installed
- **Resources**: 4GB+ RAM, 2+ CPU cores
- **Storage**: 20GB+ available space

## 📚 Documentation

### **Getting Started**
- **[Quick Setup Guide](docs/QUICK_SETUP.md)** - Fast installation and setup
- **[Project Structure](PROJECT_STRUCTURE.md)** - Detailed project organization
- **[Scripts Documentation](scripts/README.md)** - Core pipeline usage

### **Deployment Guides**
- **[AWS Deployment](deployment/docs/AWS_DEPLOYMENT_GUIDE.md)** - Complete AWS setup
- **[Docker Deployment](deployment/docs/DOCKER_DEPLOYMENT_GUIDE.md)** - Container usage
- **[Performance Monitoring](deployment/docs/AWS_PERFORMANCE_MONITORING.md)** - Optimization
- **[Cost Optimization](deployment/docs/AWS_COST_OPTIMIZATION.md)** - Cost reduction

### **Specialized Documentation**
- **[Wild Mouse Tools](docs/README_wild_mouse_scraper.md)** - Wild mouse genomics
- **[Data Formats](data/README.md)** - Input/output specifications
- **[Reference Genomes](reference/README.md)** - Reference management

## 🔧 Configuration

### **Basic Configuration**
```bash
# Environment variables
export OUTDIR="custom_results"        # Output directory
export REF="custom_reference.fasta"   # Reference genome
export THREADS=8                      # Number of threads
```

### **AWS Configuration**
```bash
# AWS-specific settings
export AWS_DEFAULT_REGION="us-east-1"
export PARALLEL_JOBS=4               # Parallel SRR processing
export ENABLE_MONITORING=true        # CloudWatch integration
```

### **Container Configuration**
```bash
# Docker environment
export PARALLEL_JOBS=4
export THREADS_PER_JOB=2
export FAST_STORAGE_PATH="/mnt/nvme-temp"
```

## 📈 Usage Examples

### **Basic Processing**
```bash
# Single sample
echo "SRR13735263" > my_sample.txt
./scripts/seqGet.sh my_sample.txt

# Multiple samples
./scripts/seqGet.sh data/srr_list.txt
```

### **Wild Mouse Analysis**
```bash
# Fetch metadata and download
python scripts/fetch_wild_mouse_genomes.py --output wild_metadata.csv
./scripts/download_wild_mouse_bams.sh wild_metadata.csv
```

### **Container Processing**
```bash
# Interactive development
docker run -it --rm \
  -v $(pwd)/data:/data \
  -v $(pwd)/results:/pipeline/results \
  mito-pipeline-aws interactive

# Batch processing
docker-compose up -d
```

### **AWS Batch Processing**
```bash
# Submit large batch job
aws batch submit-job \
  --job-name mito-pipeline-batch \
  --job-queue mito-pipeline-queue \
  --job-definition mito-pipeline-batch-job
```

## 🛠 Troubleshooting

### **Common Issues**

#### Tool Not Found
```bash
# Check tool availability
which samtools bcftools bwa sam-dump

# Install missing tools
sudo apt install samtools bcftools bwa sra-tools
```

#### Download Failures
```bash
# Check network connectivity
curl -I https://sra-pub-run-odp.s3.amazonaws.com/

# Verify SRA tools configuration
vdb-config --report
```

#### Memory Issues
```bash
# Reduce parallel processing
export THREADS=2

# Check available memory
free -h
```

### **Getting Help**

1. **Check logs**: Look in `mito_results/processing_errors.log`
2. **Read documentation**: Component-specific README files
3. **Use test data**: Start with `data/test_srr.txt`
4. **Check tool versions**: Ensure compatibility

## 🔬 Scientific Applications

This pipeline is designed for:
- **Population genomics** studies of rodent mitochondrial DNA
- **Phylogenetic analysis** using mitochondrial sequences  
- **Variant analysis** in mitochondrial genomes
- **Quality control** of mitochondrial sequencing data
- **Comparative genomics** across rodent species

## 📊 Output Files

### **Per Sample Results**
- `mito_results/bam/{SRR}_mito.bam` - Sorted mitochondrial reads
- `mito_results/vcf/{SRR}.vcf.gz` - Variant calls
- `mito_results/consensus/{SRR}_consensus.fasta` - Consensus sequence

### **Logs and Monitoring**
- `mito_results/processing_success.log` - Successful processing records
- `mito_results/processing_errors.log` - Error details and troubleshooting
- `mito_results/aws_performance.log` - Performance metrics (AWS version)

## 🤝 Contributing

We welcome contributions! Please:

1. **Fork the repository** and create a feature branch
2. **Follow coding standards** and include documentation
3. **Test thoroughly** with sample data
4. **Update documentation** for new features
5. **Submit pull requests** with clear descriptions

## 📄 License

This project is open source. Please cite appropriately if used in research.

### **Tool Citations**
- **SRA Toolkit**: [NCBI SRA Tools](https://github.com/ncbi/sra-tools)
- **SAMtools/BCFtools**: Li et al. (2009) Bioinformatics
- **BWA**: Li & Durbin (2009) Bioinformatics
- **minimap2**: Li (2018) Bioinformatics

## 📞 Support

- **Documentation**: Check component README files
- **Issues**: Use GitHub issue tracker
- **Questions**: See [troubleshooting section](#-troubleshooting)
- **Community**: Bioinformatics forums and communities

---

🧬 **Ready to start?** Check out the [Quick Setup Guide](docs/QUICK_SETUP.md) or dive into [AWS deployment](deployment/docs/AWS_DEPLOYMENT_GUIDE.md) for cloud-scale processing!