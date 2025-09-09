# MT Pipeline Scripts

## 🎯 **Core Pipeline Components**

Essential scripts for mitochondrial sequence processing from SRA data to consensus sequences.

## 📋 **Main Scripts**

### **`mt_launcher.sh`**
Main entry point wrapper with logging and cleanup
- **Usage**: `./mt_launcher.sh srr_list.txt reference.fasta output_dir`
- **Features**: Background processing, comprehensive logging, BAM cleanup, Google Drive upload
- **Calls**: `mt_setup.sh` for environment setup and execution
- **Best for**: Production runs, automated deployment, complete pipeline execution

### **`mt_setup.sh`**
Environment setup and batch execution
- **Usage**: Called automatically by `mt_launcher.sh` or used directly
- **Features**: Micromamba environment setup, AWS disk configuration, system package installation
- **Calls**: `mt_coordinator.sh` for parallel processing
- **Best for**: Direct execution when environment setup is needed

### **`mt_coordinator.sh`**
Parallel batch processor using GNU parallel
- **Usage**: Called automatically by wrapper scripts
- **Features**: Resource optimization, parallel job management, NVMe storage detection
- **Configuration**: `--threads N --jobs P --resume --dry-run`

### **`mt_processor.sh`**
Core single-sample processing pipeline
- **Usage**: Called automatically by batch processor
- **Process**: SRA download → alignment → variant calling → consensus generation
- **Output**: BAM, VCF, consensus FASTA, depth analysis

## 🔧 **Utility Scripts**

### **`check_alignment_data.sh`**
Check SRA accessions for alignment data availability
- **Usage**: `./check_alignment_data.sh SRR123456` or `./check_alignment_data.sh -f accessions.txt`
- **Output**: CSV report with alignment status

### **`gdrive_upload.sh`**
Google Drive upload functionality
- **Usage**: `./gdrive_upload.sh /path/to/results`
- **Features**: OAuth authentication, progress tracking, folder organization

## 📄 **Input Files**

### **`srrs.txt`**
SRA accession list for batch download



## 🚀 **Usage**

### **Choose Your Script**

| Scenario | Use |
|----------|-----|
| **Production runs (recommended)** | `mt_launcher.sh` |
| **New environment setup** | `mt_setup.sh` |
| **Container deployment** | `mt_launcher.sh` |

### **Basic Commands**
```bash
# Complete pipeline execution (recommended - handles everything)
./mt_launcher.sh srrs.txt ../reference/reference_mt.fasta /mnt/data/results/

# Direct environment setup and processing (if needed)
./mt_setup.sh srrs.txt ../reference/reference_mt.fasta /mnt/data/results/

# Check alignment data availability
./check_alignment_data.sh -f srrs.txt -o alignment_report.csv

# Upload results to Google Drive (done automatically by mt_launcher.sh)
./gdrive_upload.sh /mnt/data/results/
```

## ⚙️ **Configuration**

### **Command Line Options**
```bash
# mt_setup.sh / mt_launcher.sh options
--threads N    # CPU threads per job (default: 4)
--jobs P       # Parallel jobs (default: 2)
--resume       # Resume interrupted processing
--dry-run      # Show commands without execution
--debug        # Enable debug mode with monitoring
```

### **Environment Variables**
```bash
DEBUG=1                # Enable resource monitoring
ENABLE_GDRIVE=true     # Enable Google Drive upload
AUTO_UPLOAD=true       # Auto-upload without prompting
```

## 🔄 **Pipeline Flow**

```
Input: SRA accession list
    ↓
mt_launcher.sh (wrapper + logging + cleanup)
    ↓
mt_setup.sh (environment setup)
    ↓
Environment setup (micromamba, system packages, AWS disk)
    ↓
Tool verification (sra-tools, minimap2, samtools, bcftools)
    ↓
mt_coordinator.sh (parallel processing)
    ↓
mt_processor.sh (per sample: download → align → consensus)
    ↓
Output: FASTA, VCF, logs, depth analysis
    ↓
gdrive_upload.sh (optional cloud backup)
```

## 📂 **Output Structure**
```
results/
├── consensus/              # Final consensus FASTA files
├── vcf/                    # Variant calling files
├── logs/                   # Processing logs per sample
├── *.depth.tsv            # Coverage depth analysis
└── run_summary.tsv        # Batch processing summary
```

## 📋 **Requirements**

### **Dependencies**
- **sra-tools**: SRA data download and extraction
- **minimap2**: Fast sequence alignment
- **samtools**: BAM file manipulation
- **bcftools**: Variant calling and consensus generation
- **parallel**: GNU parallel for batch processing

### **Storage Recommendations**
- **Reference**: `../reference/reference_mt.fasta`
- **Output**: `/mnt/data/results/` (NVMe storage recommended)
- **Temp**: `/mnt/data/` for optimal I/O performance

---

**Essential scripts for reliable mitochondrial sequence processing from SRA data to consensus sequences.**