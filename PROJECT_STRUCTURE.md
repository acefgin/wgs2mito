# Project Structure

This document describes the organization of the Rodent Mitochondrial Sequence Processing Pipeline project.

## 📁 Directory Overview

```
rodent_mt_seq/
├── README.md                           # Main project documentation
├── PROJECT_STRUCTURE.md               # This file - project organization
├── GDRIVE_INIT_GUIDE.md               # Google Drive setup guide
│
├── data/                              # Sample data and accession lists
│   ├── cas_accession_lst.txt          # M.m.castaneus samples
│   ├── mus_accession_lst.txt          # M.m.musculus samples
│   └── test_accession_lst.txt         # Test dataset
│
├── reference/                         # Mouse subspecies reference genomes
│   ├── reference_mt.fasta             # Default mitochondrial reference
│   ├── NC_010339.1 M.m.musculus.fasta    # Musculus subspecies
│   ├── NC_012387.1 M.m.castaneus.fasta   # Castaneus subspecies
│   ├── NC_006914.1 M.m.domesticus.fasta  # Domesticus subspecies
│   └── *.fasta.fai                   # FASTA index files
│
├── scripts/                           # Core validated pipeline scripts
│   ├── mt_launcher.sh              # Background execution wrapper
│   ├── mt_processor.sh                 # Core SRR processing
│   ├── mt_coordinator.sh                    # Parallel batch processing
│   ├── check_alignment_data.sh        # SRA alignment checking utility
│   ├── gdrive_upload.sh               # Google Drive upload
│   ├── srrs.txt                       # Sample SRR list
│   └── example_accessions.txt         # Example dataset
│
└── deployment/                        # Container deployment
    ├── docker/
    │   ├── Dockerfile                 # Container definition
    │   ├── docker-compose.yml         # Deployment configuration
    │   ├── mito-aliases.sh            # Convenient container aliases
    │   └── environment.yml            # Conda dependencies
    ├── scripts/
    │   ├── seqGet_aws.sh              # Container-optimized pipeline
    │   ├── mt_processor.sh             # Core processing
    │   ├── mt_coordinator.sh                # Batch processing
    │   └── upload_to_gdrive.sh        # Google Drive upload
    └── reference/                     # Reference genomes
```

## 🎯 Directory Purposes

### **`data/`** - Input Datasets
- **Purpose**: Curated accession lists for different mouse subspecies
- **Contents**: SRR accession lists organized by subspecies
- **Usage**: Input files for pipeline processing

### **`reference/`** - Mouse Subspecies References
- **Purpose**: Mitochondrial reference sequences for accurate subspecies-specific processing
- **Contents**: Reference genomes for musculus, castaneus, domesticus subspecies
- **Usage**: Reference genomes for alignment and variant calling

### **`scripts/`** - Core Pipeline Scripts
- **Purpose**: Essential validated pipeline components
- **Architecture**: 3-script core (mt_launcher.sh + mt_processor.sh + mt_coordinator.sh)
- **Utilities**: Alignment checking and Google Drive upload
- **Usage**: Direct script execution for maximum control

### **`deployment/`** - Container Deployment
- **Purpose**: Complete containerized deployment with subspecies support
- **Features**: Docker container with convenient aliases
- **Integration**: Uses validated scripts from scripts/ directory
- **Usage**: Simplified container-based processing

## 🔧 Pipeline Architecture

### Core Processing Flow

```
SRR Input → Background Execution → Parallel Processing → Individual Processing
    ↓              ↓                     ↓                    ↓
mt_launcher.sh → mt_coordinator.sh → GNU parallel → mt_processor.sh
                                                      ↓
                                           sam-dump/fasterq-dump
                                                      ↓
                                              minimap2 alignment
                                                      ↓
                                           samtools processing
                                                      ↓
                                          bcftools variant calling
                                                      ↓
                                              Final outputs
```

### Container Integration

```
deployment/scripts/seqGet_aws.sh (Container wrapper)
    ↓
Uses validated scripts:
    ├── mt_processor.sh (Core processing)
    ├── mt_coordinator.sh (Parallel processing)  
    └── upload_to_gdrive.sh (Google Drive upload)
```

### Subspecies Processing

```
Input: SRR accession list
    ↓
Container aliases:
├── mito-run-mus → NC_010339.1 M.m.musculus.fasta
├── mito-run-cas → NC_012387.1 M.m.castaneus.fasta
└── mito-run-dom → NC_006914.1 M.m.domesticus.fasta
    ↓
Validated processing pipeline
    ↓
Output: /mnt/data/mt_results/
```

## 🚀 Usage Paths

### **Container Usage** (Recommended)
```bash
cd deployment/
source docker/mito-aliases.sh
mito-run-mus                    # M.m.musculus processing
```

### **Direct Script Usage**
```bash
cd scripts/
./mt_launcher.sh srrs.txt ../reference/NC_010339.1\ M.m.musculus.fasta /mnt/data/results/
```

### **Batch Processing**
```bash
cd scripts/
./mt_coordinator.sh srrs.txt ../reference/reference_mt.fasta /mnt/data/results/ --threads 4 --jobs 2
```

## 📊 Data Flow

### Input Processing
```
data/accession_lists → scripts/validated_pipeline → /mnt/data/mt_results/
```

### Container Processing
```
deployment/data → container/validated_scripts → /mnt/data/mt_results/
```

### Results Structure
```
/mnt/data/mt_results/
├── consensus/              # Final consensus FASTA files
├── vcf/                   # Variant calling files
├── logs/                  # Processing logs
├── *.depth.tsv           # Depth analysis files
└── run_summary.tsv       # Batch processing summary
```

## 🛠️ File Types

### **Scripts (`.sh`)**
- **Pipeline Components**: Background execution, core processing, batch processing
- **Utilities**: Alignment checking, Google Drive upload
- **Container Scripts**: Container-optimized wrappers

### **Configuration Files**
- **`environment.yml`** - Conda dependencies for container
- **`docker-compose.yml`** - Container orchestration
- **`mito-aliases.sh`** - Container aliases

### **Data Files**
- **`.txt`** - SRR accession lists (input data)
- **`.fasta`** - Reference genome sequences
- **`.fai`** - FASTA index files

### **Documentation (`.md`)**
- **User guides** - Setup and usage instructions
- **Technical documentation** - Architecture and configuration

## 🔄 Workflow Options

### **Simple Container Workflow**
```
Load aliases → Build container → Process data → Check results
```

### **Direct Script Workflow**
```
Prepare data → Run background script → Monitor logs → Access results
```

### **Subspecies-Specific Workflow**
```
Select subspecies → Use subspecies alias → Automated processing → Subspecies-specific results
```

## 🎯 Quick Navigation

### **For New Users**
- **Start here**: [README.md](README.md) - Main documentation
- **Container setup**: [deployment/README.md](deployment/README.md)
- **Google Drive**: [GDRIVE_INIT_GUIDE.md](GDRIVE_INIT_GUIDE.md)

### **For Advanced Users**
- **Core scripts**: [scripts/README.md](scripts/README.md)
- **Pipeline components**: `scripts/mt_launcher.sh`
- **Utilities**: `scripts/check_alignment_data.sh`

### **For Container Users**
- **Docker setup**: [deployment/docker/README.md](deployment/docker/README.md)
- **Aliases**: `deployment/docker/mito-aliases.sh`
- **Container scripts**: `deployment/scripts/`

## 🔧 Key Components

### **Core Pipeline Scripts**
- **`mt_launcher.sh`** - Background execution with logging
- **`mt_processor.sh`** - Core SRR processing logic
- **`mt_coordinator.sh`** - Parallel batch processing

### **Subspecies References**
- **M.m.musculus** - Laboratory mouse reference
- **M.m.castaneus** - Southeast Asian house mouse reference
- **M.m.domesticus** - Western European house mouse reference

### **Container Deployment**
- **Docker container** - Self-contained processing environment
- **Convenient aliases** - Simple commands for common tasks
- **Volume mounting** - Optimized for /mnt/data storage

### **Utilities**
- **Alignment checker** - Verify SRA data availability
- **Google Drive upload** - Cloud backup functionality
- **Test datasets** - Sample data for validation

## 📈 Performance Features

- **NVMe Optimization**: Automatic detection and use of high-speed storage
- **Parallel Processing**: Configurable job count for optimal resource usage
- **Background Execution**: Non-blocking processing with comprehensive logging
- **Storage Management**: Automatic cleanup to save space
- **Subspecies Accuracy**: Reference-specific processing for better results

---

This organized structure supports both simple container usage and advanced direct script control for mitochondrial sequence extraction from mouse genomics data.