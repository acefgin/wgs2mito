# Quick Setup Guide

## 🚀 Fast Installation (Choose One)

### Option 1: Conda/Mamba (Recommended)
```bash
# Install mamba (faster than conda)
curl -L -O https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-$(uname)-$(uname -m).sh
bash Miniforge3-$(uname)-$(uname -m).sh

# Create environment with all tools
mamba create -n mito_pipeline -c bioconda -c conda-forge \
    samtools bcftools bwa minimap2 sra-tools

# Activate and run
mamba activate mito_pipeline
./rodent_mito_consensus_get_with_progress.sh
```

### Option 2: Ubuntu/Debian
```bash
sudo apt update
sudo apt install samtools bcftools bwa minimap2

# Install SRA Toolkit
wget https://ftp-trace.ncbi.nlm.nih.gov/sra/sdk/current/sratoolkit.current-ubuntu64.tar.gz
tar -xzf sratoolkit.current-ubuntu64.tar.gz
sudo mv sratoolkit.*/bin/* /usr/local/bin/

# Run script
./rodent_mito_consensus_get_with_progress.sh
```

### Option 3: macOS with Homebrew
```bash
brew install samtools bcftools bwa minimap2 sratoolkit
./rodent_mito_consensus_get_with_progress.sh
```

## ✅ Quick Verification
```bash
# Check all tools are installed
samtools --version && bcftools --version && bwa && minimap2 --version
sam-dump --version && prefetch --version && fasterq-dump --version
```

## 🔧 Minimum Requirements
- **Tools**: samtools, bcftools, sra-tools, (bwa OR minimap2)
- **RAM**: 8GB+ (16GB+ recommended)
- **Storage**: 50GB+ free space
- **Network**: Stable internet connection

## 🏃‍♂️ Run Script
```bash
chmod +x rodent_mito_consensus_get_with_progress.sh
./rodent_mito_consensus_get_with_progress.sh [optional_srr_list.txt]
```

📖 **For detailed instructions, see `INSTALLATION_GUIDE.md`**
