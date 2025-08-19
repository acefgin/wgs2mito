# Rodent Mitochondrial Consensus Pipeline

An intelligent, adaptive pipeline for extracting mitochondrial sequences from SRA data and generating consensus sequences.

## 🧬 Overview

This pipeline automatically processes SRA (Sequence Read Archive) data to extract mitochondrial reads and generate consensus sequences. It uses an intelligent decision tree to choose the optimal approach based on data availability:

- **Smart Detection**: Automatically detects if SRA alignments are available
- **Dual Strategy**: Uses `sam-dump` for aligned data or `prefetch+alignment` for raw data
- **Robust Fallback**: Automatically switches methods if one fails
- **Progress Monitoring**: Real-time progress tracking with file growth monitoring
- **Comprehensive Logging**: Detailed success/error logs for troubleshooting

## 🔄 How It Works

```
For each SRR accession:
├─ Check if SRA alignments exist
│  ├─ YES → sam-dump --aligned-region chrM/MT (fast)
│  └─ NO  → prefetch + fasterq-dump + align (universal)
├─ Sort and index BAM files
├─ Call variants (haploid, mitochondrial)
├─ Generate consensus FASTA
└─ Clean up temporary files
```

## 📁 Project Structure

```
rodent_mt_seq/
├── rodent_mito_consensus_get_with_progress.sh  # Main pipeline script
├── srr_list.txt                               # Input SRR accessions
├── reference_mt.fasta                         # Mitochondrial reference
├── README.md                                  # This file
├── INSTALLATION_GUIDE.md                     # Detailed setup instructions
├── QUICK_SETUP.md                            # Fast installation guide
└── mito_results/                              # Output directory
    ├── bam/                                   # Aligned BAM files
    ├── vcf/                                   # Variant call files  
    ├── consensus/                             # Consensus FASTA files
    ├── sra_cache/                             # SRA download cache
    ├── processing_errors.log                 # Error log
    └── processing_success.log                # Success log
```

## 🚀 Quick Start

### 1. Install Dependencies
```bash
# Option A: Using conda/mamba (recommended)
mamba create -n mito_pipeline -c bioconda -c conda-forge \
    samtools bcftools bwa minimap2 sra-tools
mamba activate mito_pipeline

# Option B: See QUICK_SETUP.md for other installation methods
```

### 2. Prepare Input
```bash
# Create or edit SRR list
echo "SRR13735263" > srr_list.txt
echo "SRR13735264" >> srr_list.txt

# Ensure reference file exists
ls reference_mt.fasta
```

### 3. Run Pipeline
```bash
chmod +x rodent_mito_consensus_get_with_progress.sh
./rodent_mito_consensus_get_with_progress.sh
```

## 📋 Required Tools

| Tool | Purpose | Status Check |
|------|---------|--------------|
| **samtools** | BAM manipulation | `samtools --version` |
| **bcftools** | Variant calling | `bcftools --version` |
| **sra-tools** | SRA data access | `sam-dump --version` |
| **bwa** or **minimap2** | Sequence alignment | `bwa` / `minimap2 --version` |

## 📊 Output Files

### Per SRR Accession:
- `mito_results/bam/{SRR}_mito.bam` - Sorted mitochondrial reads
- `mito_results/vcf/{SRR}.vcf.gz` - Variant calls
- `mito_results/consensus/{SRR}_consensus.fasta` - Consensus sequence

### Logs:
- `mito_results/processing_success.log` - Successful processing records
- `mito_results/processing_errors.log` - Error details and troubleshooting info

## 🔧 Configuration

The script automatically configures optimal settings, but you can customize:

### SRA Cache Location
```bash
# Script auto-configures, or set manually:
vdb-config --set /repository/user/main/public/root=/path/to/cache
```

### Thread Usage
Edit the script to modify thread counts:
- BWA alignment: `-t 4` (line ~155)
- fasterq-dump: `--threads 4` (line ~141)

## 📈 Performance Tips

1. **Use SSD storage** for cache and output directories
2. **Allocate sufficient RAM** (16GB+ recommended)
3. **Stable network connection** for SRA downloads
4. **Monitor disk space** - cache files can be large

## 🛠 Troubleshooting

### Script Reports Tool Status
The script checks tool availability at startup:
```
✓ sam-dump available for aligned region extraction
✓ sra-stat available for alignment detection  
✓ prefetch available for reliable downloads
✓ fasterq-dump available for FASTQ conversion
✓ BWA available for alignment
```

### Common Issues
1. **Tools missing**: See `INSTALLATION_GUIDE.md`
2. **Network errors**: Check internet connection and firewall
3. **Disk space**: Ensure 50GB+ free space
4. **Memory errors**: Reduce thread counts or increase RAM

### Check Logs
```bash
# View recent errors
tail -20 mito_results/processing_errors.log

# View successful completions
tail -20 mito_results/processing_success.log
```

## 🔬 Scientific Use

This pipeline is designed for:
- **Population genomics** studies of rodent mitochondrial DNA
- **Phylogenetic analysis** using mitochondrial sequences  
- **Variant analysis** in mitochondrial genomes
- **Quality control** of mitochondrial sequencing data

### Citation
If you use this pipeline in your research, please cite the relevant tools:
- SRA Toolkit: [NCBI SRA Tools](https://github.com/ncbi/sra-tools)
- SAMtools/BCFtools: Li et al. (2009) Bioinformatics
- BWA: Li & Durbin (2009) Bioinformatics
- minimap2: Li (2018) Bioinformatics

## 📚 Documentation

- **`INSTALLATION_GUIDE.md`** - Comprehensive installation instructions
- **`QUICK_SETUP.md`** - Fast setup for common systems
- **Script comments** - Detailed inline documentation

## 🤝 Contributing

Feel free to submit issues or improvements. The pipeline is designed to be:
- **Robust**: Handles various data types and failure modes
- **Efficient**: Uses optimal tools and approaches
- **Transparent**: Comprehensive logging and progress reporting
- **Maintainable**: Well-documented and modular code

## 📄 License

This pipeline script is provided as-is for research use. Individual tools maintain their respective licenses.
