# Scripts Directory

This directory contains the core pipeline scripts and utilities for processing mitochondrial sequences.

## 📋 Core Scripts

### **Main Pipeline Scripts**

#### `seqGet.sh` 
**Purpose**: Complete mitochondrial consensus pipeline with advanced features
- **Features**: Parallel processing, progress monitoring, error handling
- **Input**: SRR accession list, reference genome
- **Output**: BAM files, VCF files, consensus sequences  
- **Usage**: `./seqGet.sh [srr_list.txt]`

#### `../deployment/scripts/seqGet_aws.sh` (AWS-Optimized)
**Purpose**: Enhanced pipeline with alignment modes and AWS optimization
- **Features**: Alignment-free + alignment modes, subspecies support, parallel processing
- **Modes**: Alignment-free (default), streaming alignment, adaptive alignment
- **Subspecies**: Auto-detection or manual selection (musculus, castaneus, domesticus)
- **Input**: SRR accession list, reference genome
- **Output**: BAM files, mitochondrial FASTA sequences
- **Usage**: `ENABLE_ALIGNMENT_MODE=true ./deployment/scripts/seqGet_aws.sh [accession_list.txt]`

#### `rodent_mito_consensus_get.sh`
**Purpose**: Simple mitochondrial consensus pipeline
- **Features**: Basic processing, minimal dependencies
- **Input**: SRR accession list
- **Output**: Consensus FASTA sequences
- **Usage**: `./rodent_mito_consensus_get.sh [srr_list.txt]`

### **Data Acquisition Scripts**

#### `download_wild_mouse_bams.sh`
**Purpose**: Download pre-aligned BAM files for wild mouse samples
- **Features**: Metadata-driven downloads, quality filtering
- **Input**: Wild mouse genome metadata CSV
- **Output**: Downloaded BAM files with metadata
- **Usage**: `./download_wild_mouse_bams.sh [metadata.csv]`

#### `fetch_wild_mouse_genomes.py`
**Purpose**: Fetch metadata for wild mouse genome datasets
- **Features**: Web scraping, data validation, CSV export
- **Input**: Search parameters, filters
- **Output**: Structured metadata CSV file
- **Usage**: `python fetch_wild_mouse_genomes.py [options]`

## 🚀 Quick Start

### **Process SRA Data**
```bash
# Basic processing
./seqGet.sh ../data/srr_list.txt

# Simple consensus only
./rodent_mito_consensus_get.sh ../data/srr_list.txt
```

### **Download Wild Mouse Data**
```bash
# Fetch metadata first
python fetch_wild_mouse_genomes.py --output ../data/metadata.csv

# Download BAM files
./download_wild_mouse_bams.sh ../data/metadata.csv
```

## 📊 Script Comparison

| Script | Complexity | Speed | Features | Best For |
|--------|------------|-------|----------|----------|
| `seqGet.sh` | High | Fast | Full pipeline, monitoring | Production use |
| `rodent_mito_consensus_get.sh` | Low | Medium | Basic consensus | Quick testing |
| `download_wild_mouse_bams.sh` | Medium | Variable | Batch downloads | Wild mouse studies |
| `fetch_wild_mouse_genomes.py` | Medium | Fast | Metadata collection | Data discovery |

## 🔧 Prerequisites

### **System Requirements**
- **Linux/macOS**: Bash shell environment
- **Tools**: samtools, bcftools, SRA tools
- **Network**: Internet access for SRA/web data
- **Storage**: Sufficient space for downloads

### **Software Dependencies**
```bash
# Bioinformatics tools
samtools --version    # >= 1.15
bcftools --version    # >= 1.15
sam-dump --version    # SRA toolkit

# System tools
curl --version        # For downloads
parallel --version    # For parallel processing (seqGet.sh)
python3 --version     # >= 3.7 (for Python scripts)
```

### **Python Requirements**
```bash
# Install Python dependencies
pip install -r ../tools/requirements.txt
```

## 📝 Usage Examples

### **Single SRR Processing**
```bash
# Create single SRR test
echo "SRR13735263" > test_single.txt
./seqGet.sh test_single.txt
```

### **Batch Processing**
```bash
# Process multiple samples
./seqGet.sh ../data/srr_list.txt
```

### **Custom Reference**
```bash
# Use custom reference genome
export REF="/path/to/custom_reference.fasta"
./seqGet.sh ../data/srr_list.txt
```

### **Wild Mouse Analysis**
```bash
# Complete wild mouse workflow
python fetch_wild_mouse_genomes.py --species "Mus musculus" --output metadata.csv
./download_wild_mouse_bams.sh metadata.csv
# Process downloaded data with main pipeline
```

## 🛠️ Configuration

### **Environment Variables**

#### For `seqGet.sh`:
```bash
export OUTDIR="custom_results"     # Output directory
export REF="custom_ref.fasta"      # Reference genome
export THREADS=8                   # Number of threads
export USE_COLORS=false           # Disable colored output
```

#### For download scripts:
```bash
export DOWNLOAD_DIR="/data/downloads"  # Download location
export MAX_PARALLEL=4                  # Parallel downloads
export RETRY_COUNT=3                   # Download retries
```

## 📋 Output Structure

### **seqGet.sh outputs:**
```
mito_results/
├── bam/           # Sorted BAM files
├── vcf/           # Variant call files
├── consensus/     # Consensus sequences
└── logs/          # Processing logs
```

### **Wild mouse downloads:**
```
downloads/
├── bam_files/     # Downloaded BAM files
├── metadata/      # Sample metadata
└── logs/          # Download logs
```

## 🔍 Troubleshooting

### **Common Issues**

#### Script won't execute:
```bash
chmod +x *.sh  # Make scripts executable
```

#### Missing dependencies:
```bash
# Check tool availability
which samtools bcftools sam-dump
# Install missing tools (see ../docs/QUICK_SETUP.md)
```

#### Download failures:
```bash
# Check network connectivity
curl -I https://www.ebi.ac.uk/ena/
# Increase retry count
export RETRY_COUNT=5
```

#### Memory issues:
```bash
# Reduce parallel processing
export THREADS=2
# Process smaller batches
split -l 10 large_srr_list.txt batch_
```

## 📚 Additional Resources

- **Main Documentation**: [`../README.md`](../README.md)
- **Quick Setup**: [`../docs/QUICK_SETUP.md`](../docs/QUICK_SETUP.md)
- **AWS Deployment**: [`../deployment/docs/AWS_DEPLOYMENT_GUIDE.md`](../deployment/docs/AWS_DEPLOYMENT_GUIDE.md)
- **Docker Deployment**: [`../deployment/docs/DOCKER_DEPLOYMENT_GUIDE.md`](../deployment/docs/DOCKER_DEPLOYMENT_GUIDE.md)

## 🤝 Contributing

When adding new scripts to this directory:

1. **Follow naming conventions**: Use descriptive names with appropriate extensions
2. **Add documentation**: Include usage comments and help functions
3. **Handle errors**: Implement proper error checking and cleanup
4. **Make executable**: `chmod +x new_script.sh`
5. **Update this README**: Document new scripts and their purpose
