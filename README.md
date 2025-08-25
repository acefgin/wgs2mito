# Rodent Mitochondrial Sequence Processing Pipeline

An intelligent, adaptive pipeline for extracting mitochondrial sequences from SRA data and generating consensus sequences, with comprehensive AWS deployment capabilities.

## 🧬 Overview

This pipeline automatically processes SRA (Sequence Read Archive) data to extract mitochondrial reads and generate consensus sequences. It uses an intelligent decision tree to choose the optimal approach based on data availability and provides multiple deployment options from local processing to cloud-scale AWS deployments.

### ✨ Key Features

- **🔍 Smart Detection**: Automatically detects if SRA alignments are available
- **🚀 Dual Strategy**: Uses `sam-dump` for aligned data or `fasterq-dump + alignment` for raw data
- **🧬 Subspecies-Aware**: Supports multiple mouse subspecies references (musculus, castaneus, domesticus)
- **⚡ Streaming Alignment**: minimap2-based streaming alignment without full WGS download
- **🎯 Alignment Modes**: Flexible alignment-free or alignment-based processing modes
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
│   ├── accession_lst.txt            # Sample SRR accession list
│   ├── test_accession_lst.txt       # Test dataset
│   └── wild_mouse_genomes_data.csv  # Wild mouse metadata
│
├── reference/                   # 🧬 Reference genome files
│   ├── reference_mt.fasta      # Default mouse mitochondrial reference
│   ├── NC_010339.1 M.m.musculus.fasta    # M. m. musculus subspecies reference
│   ├── NC_012387.1 M.m.castaneus.fasta   # M. m. castaneus subspecies reference
│   ├── NC_006914.1 M.m.domesticus.fasta  # M. m. domesticus subspecies reference
│   └── *.fasta.fai             # FASTA indices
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
PARALLEL_JOBS=8 THREADS_PER_JOB=1  ./scripts/seqGet_aws.sh ../data/accession_lst.txt
```

### **Option 2-1: Docker headless mode**
```bash
# 1. Start new jobs in headless mode
docker run -d -v $(pwd)/data:/data  -v /mnt/data/results:/pipeline/results:rw   -e PARALLEL_JOBS=8   -e THREADS_PER_JOB=1   mito-pipeline-aws process /data/accession_lst.txt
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

### **Alignment Mode (Default - NEW)**
```
For each SRR accession:
├─ Select subspecies reference (auto-detect or manual)
├─ Choose alignment strategy (ADAPTIVE by default):
│  ├─ ADAPTIVE (Default) → try sam-dump + realignment first, fallback to streaming
│  └─ STREAMING → fasterq-dump | minimap2 | filter MT reads
├─ Sort and index aligned BAM files
├─ Generate subspecies-specific FASTA sequences
├─ Enable variant calling compatibility
└─ Clean up temporary files
```

### **Alignment-Free Mode (Legacy)**
```
For each SRR accession:
├─ Check if SRA alignments exist
│  ├─ YES → sam-dump --aligned-region chrM/MT (fast)
│  └─ NO  → fasterq-dump FASTA extraction (no alignment)
├─ Sort and index BAM files
├─ Generate mitochondrial FASTA sequences
└─ Clean up temporary files
```

## 📊 Performance & Scalability

### **Local Performance**
- **Single Sample (Alignment Mode - Default)**: 10-30 minutes depending on data size and subspecies
- **Single Sample (Alignment-Free - Legacy)**: 5-15 minutes depending on data size
- **Batch Processing**: Parallel execution for multiple samples
- **Resource Usage**: 2-8 GB RAM, 4-16 CPU cores optimal
- **Streaming Alignment**: ~2-3x slower than sam-dump, 5-10x faster than full WGS download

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

### **Alignment Mode Configuration (Default)**
```bash
# Alignment mode settings (default enabled)
export ENABLE_ALIGNMENT_MODE=true           # Set to false to use legacy alignment-free mode
export ALIGNMENT_MODE="adaptive"            # adaptive (default), streaming
export SUBSPECIES_REF="auto"               # auto, musculus, castaneus, domesticus
export PREFERRED_ALIGNER="minimap2"        # minimap2, bwa
export ENABLE_SUBSPECIES_DETECTION=true    # Auto-detect subspecies from SRR names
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

### **Basic Processing (Default Alignment Mode)**
```bash
# Default processing with alignment mode enabled (adaptive)
./deployment/scripts/seqGet_aws.sh data/accession_lst.txt

# Single sample with default alignment mode
echo "SRR13735263" > my_sample.txt
./deployment/scripts/seqGet_aws.sh my_sample.txt
```

### **Legacy Alignment-Free Mode**
```bash
# Disable alignment mode for faster processing (legacy behavior)
ENABLE_ALIGNMENT_MODE=false ./deployment/scripts/seqGet_aws.sh data/accession_lst.txt

# Original script (alignment-free only)
./scripts/seqGet.sh data/srr_list.txt
```

### **Advanced Alignment Mode Examples**
```bash
# Default adaptive mode (recommended for most use cases)
./deployment/scripts/seqGet_aws.sh data/accession_lst.txt

# Use specific subspecies reference
SUBSPECIES_REF=castaneus ./deployment/scripts/seqGet_aws.sh data/cas_accession_lst.txt

# Use streaming mode instead of adaptive
ALIGNMENT_MODE=streaming ./deployment/scripts/seqGet_aws.sh data/accession_lst.txt

# Parallel processing with default alignment mode
PARALLEL_JOBS=4 THREADS_PER_JOB=2 ./deployment/scripts/seqGet_aws.sh data/dom_accession_lst.txt

# Auto-detect subspecies from SRR names (default behavior)
./deployment/scripts/seqGet_aws.sh data/mixed_accession_lst.txt
```

### **Wild Mouse Analysis**
```bash
# Fetch metadata and download
python scripts/fetch_wild_mouse_genomes.py --output wild_metadata.csv
./scripts/download_wild_mouse_bams.sh wild_metadata.csv
```

### **Container Processing**
```bash
# Interactive development (default alignment mode)
docker run -it --rm \
  -v $(pwd)/data:/data \
  -v $(pwd)/results:/pipeline/results \
  mito-pipeline-aws interactive

# Container with specific subspecies reference
docker run -it --rm \
  -v $(pwd)/data:/data \
  -v $(pwd)/results:/pipeline/results \
  -e SUBSPECIES_REF=musculus \
  mito-pipeline-aws interactive

# Container with legacy alignment-free mode
docker run -it --rm \
  -v $(pwd)/data:/data \
  -v $(pwd)/results:/pipeline/results \
  -e ENABLE_ALIGNMENT_MODE=false \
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

# Disable alignment mode if memory constrained
export ENABLE_ALIGNMENT_MODE=false
```

#### Alignment Mode Issues
```bash
# Check if minimap2 is available
which minimap2

# Install minimap2 if missing
sudo apt install minimap2

# Check subspecies reference files
ls -la reference/NC_*.fasta

# Disable subspecies detection if problematic
export ENABLE_SUBSPECIES_DETECTION=false

# Force specific subspecies reference
export SUBSPECIES_REF=musculus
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

## 🧬 Alignment Mode Features (NEW)

### **Subspecies Support**
The pipeline now supports subspecies-specific processing:

| Subspecies | Reference File | Description |
|------------|---------------|-------------|
| **musculus** | `NC_010339.1 M.m.musculus.fasta` | *Mus musculus musculus* - laboratory strain |
| **castaneus** | `NC_012387.1 M.m.castaneus.fasta` | *Mus musculus castaneus* - Southeast Asian |
| **domesticus** | `NC_006914.1 M.m.domesticus.fasta` | *Mus musculus domesticus* - Western European |
| **auto** | Detected from SRA metadata | Automatic subspecies detection |

### **Alignment Strategies**

#### **1. Streaming Mode** (Recommended)
- **Process**: fasterq-dump → minimap2 → filter MT reads → BAM
- **Benefits**: No index required, memory efficient, works with all read types
- **Use case**: General purpose, mixed data types

#### **2. Adaptive Mode** (Fastest)
- **Process**: Try sam-dump + realignment → fallback to streaming
- **Benefits**: Fastest when SRA alignments exist, intelligent fallback
- **Use case**: Mixed datasets with some pre-aligned data

### **Configuration Options**

| Variable | Values | Default | Description |
|----------|--------|---------|-------------|
| `ENABLE_ALIGNMENT_MODE` | true/false | **true** | Enable alignment-based processing |
| `ALIGNMENT_MODE` | streaming/adaptive | **adaptive** | Alignment strategy |
| `SUBSPECIES_REF` | auto/musculus/castaneus/domesticus | auto | Reference selection |
| `PREFERRED_ALIGNER` | minimap2/bwa | minimap2 | Alignment tool preference |
| `ENABLE_SUBSPECIES_DETECTION` | true/false | true | Auto-detect subspecies |

### **Benefits of Alignment Mode**
- ✅ **Subspecies-specific alignment** - Better accuracy for subspecies variants
- ✅ **Variant calling ready** - Properly aligned BAM files
- ✅ **Quality filtering** - Alignment-based quality metrics
- ✅ **Streaming processing** - No full WGS download required
- ✅ **Backward compatible** - Original mode still available

### **When to Use Which Mode**

#### **Use Alignment Mode (Default - Recommended):**
- ✅ Need subspecies-specific analysis
- ✅ Planning variant calling downstream
- ✅ Want alignment quality filtering
- ✅ Have subspecies-specific samples
- ✅ General-purpose processing

#### **Use Alignment-Free Mode (Legacy) When:**
- ✅ Speed is most important
- ✅ Only need sequence extraction (no variant calling)
- ✅ Processing mixed species data
- ✅ Limited computational resources
- ✅ Working with legacy workflows

## 📊 Output Files

### **Per Sample Results**
- `mito_results/bam/{SRR}_mito.bam` - Sorted mitochondrial reads (aligned when using alignment mode)
- `mito_results/mito_fasta/{SRR}_mito_sequences.fasta` - Mitochondrial sequences
- `mito_results/vcf/{SRR}.vcf.gz` - Variant calls (when using variant calling)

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