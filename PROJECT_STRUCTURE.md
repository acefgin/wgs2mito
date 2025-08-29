# Project Structure

This document describes the organized structure of the Rodent Mitochondrial Sequence Processing Pipeline project.

## 📁 Directory Overview

```
rodent_mt_seq/
├── README.md                           # Main project documentation
├── PROJECT_STRUCTURE.md               # This file - project organization guide
├── .gitignore                         # Git ignore rules
│
├── data/                              # 📊 Sample data and test files
│   ├── accession_lst.txt              # Main accession list (updated naming)
│   ├── srr_list.txt                   # Legacy SRR accession list
│   ├── cas_accession_lst.txt          # Castaneus subspecies accessions
│   ├── dom_accession_lst.txt          # Domesticus subspecies accessions
│   ├── test_srr_list.txt              # Test dataset for development
│   └── wild_mouse_genomes_data.csv    # Wild mouse genome metadata
│
├── reference/                         # 🧬 Reference genome files
│   ├── reference_mt.fasta             # Default mitochondrial reference
│   ├── NC_010339.1 M.m.musculus.fasta    # Musculus subspecies reference
│   ├── NC_012387.1 M.m.castaneus.fasta   # Castaneus subspecies reference
│   ├── NC_006914.1 M.m.domesticus.fasta  # Domesticus subspecies reference
│   └── *.fasta.fai                   # FASTA index files
│
├── scripts/                           # 🔧 Core pipeline scripts
│   ├── seqGet.sh                      # Original mitochondrial pipeline script
│   ├── rodent_mito_consensus_get.sh   # Simple consensus pipeline
│   ├── download_wild_mouse_bams.sh    # Wild mouse BAM download utility
│   └── fetch_wild_mouse_genomes.py    # Genome metadata fetcher
│
├── tools/                             # 🛠️ Tool configurations
│   └── requirements.txt               # Python package requirements
│
├── docs/                              # 📚 Additional documentation
│   ├── QUICK_SETUP.md                 # Quick installation guide
│   └── README_wild_mouse_scraper.md   # Wild mouse data scraper docs
│
├── tests/                             # 🧪 Test files (for future use)
│   └── (test files would go here)
│
└── deployment/                        # 🚀 Deployment configurations
    ├── README.md                      # Deployment directory overview
    │
    ├── docker/                        # 🐳 Docker containerization
    │   ├── Dockerfile                 # Container definition
    │   ├── .dockerignore              # Docker build exclusions
    │   ├── environment.yml            # Conda environment
    │   ├── docker-compose.yml         # Local deployment
    │   └── docker-compose.aws.yml     # AWS deployment
    │
    ├── aws/                           # ☁️ AWS service configs
    │   ├── aws-ecs-task-definition.json    # ECS task definition
    │   └── aws-batch-job-definition.json   # Batch job definition
    │
    ├── scripts/                       # 🔧 Deployment scripts
    │   ├── seqGet_aws.sh              # AWS-optimized pipeline (alignment-free + alignment modes)
    │   ├── upload_to_gdrive.sh        # Google Drive upload utility
    │   ├── utilities/                 # Utility scripts
    │   │   ├── setup_aws_environment.sh   # EC2 setup automation
    │   │   ├── container_entrypoint.sh    # Docker entrypoint
    │   │   ├── monitor_container.sh       # Container monitoring
    │   │   ├── benchmark_container.sh     # Performance testing
    │   │   ├── cleanup_uploaded_fasta.sh  # FASTA cleanup utility
    │   │   ├── storage_optimization.sh    # Storage optimization
    │   │   ├── test_alignment_mode.sh     # Alignment mode testing
    │   │   ├── test_gdrive_integration.sh # Google Drive integration testing
    │   │   ├── gdrive_config_example.sh   # Google Drive config example
    │   │   └── drive_upload_user_device_oauth.py # OAuth helper
    │   └── deploy-scripts/            # Build utilities
    │       └── build-and-push.sh      # ECR deployment
    │
    └── docs/                          # 📖 Deployment documentation
        ├── AWS_DEPLOYMENT_GUIDE.md         # AWS deployment guide
        ├── AWS_PERFORMANCE_MONITORING.md   # Performance monitoring
        ├── AWS_COST_OPTIMIZATION.md        # Cost optimization
        ├── DOCKER_DEPLOYMENT_GUIDE.md      # Docker guide
        └── google_drive_upload.md          # Google Drive integration
```

## 🎯 Directory Purposes

### **Core Directories**

- **`data/`** - Sample datasets, test files, and metadata
  - Contains example SRR lists for testing
  - Wild mouse genome metadata
  - Small test datasets for development

- **`reference/`** - Reference genome files
  - Mitochondrial reference sequences
  - Index files for fast access
  - Future: species-specific references

- **`scripts/`** - Core pipeline executables
  - Main processing scripts
  - Data download utilities
  - Simple analysis tools

### **Support Directories**

- **`tools/`** - Tool configurations and requirements
  - Python package dependencies
  - Future: tool version specifications

- **`docs/`** - Additional documentation
  - Setup guides
  - Tool-specific documentation
  - Protocol descriptions

- **`tests/`** - Testing framework (future)
  - Unit tests for scripts
  - Integration tests
  - Performance benchmarks

### **Deployment Directory**

- **`deployment/`** - Complete deployment solution
  - Containerization files
  - Cloud deployment configurations
  - Monitoring and optimization tools
  - Comprehensive deployment documentation

## 🚀 Quick Navigation

### **For Users**
- Start with: [`README.md`](README.md)
- Quick setup: [`docs/QUICK_SETUP.md`](docs/QUICK_SETUP.md)
- Run pipeline: [`scripts/seqGet.sh`](scripts/seqGet.sh)

### **For Developers**
- Core script: [`scripts/seqGet.sh`](scripts/seqGet.sh)
- Test data: [`data/test_srr_list.txt`](data/test_srr_list.txt)
- Requirements: [`tools/requirements.txt`](tools/requirements.txt)

### **For Deployment**
- Docker: [`deployment/docker/`](deployment/docker/)
- AWS: [`deployment/aws/`](deployment/aws/)
- Guides: [`deployment/docs/`](deployment/docs/)

## 📋 File Types and Purposes

### **Scripts (`.sh`, `.py`)**
- **Executable pipeline components**
- **Data processing utilities**
- **Setup and configuration scripts**

### **Configuration Files**
- **`requirements.txt`** - Python dependencies
- **`environment.yml`** - Conda environment
- **`docker-compose.yml`** - Container orchestration
- **`*.json`** - AWS service definitions

### **Data Files**
- **`.txt`** - SRR accession lists
- **`.csv`** - Metadata and results
- **`.fasta`** - Reference sequences

### **Documentation (`.md`)**
- **Setup guides** - Installation instructions
- **User guides** - Usage documentation
- **Deployment guides** - Cloud deployment

## 🔄 Workflow Paths

### **Basic Pipeline**
```
data/srr_list.txt → scripts/seqGet.sh → results/
```

### **AWS Deployment**
```
deployment/scripts/utilities/setup_aws_environment.sh → 
deployment/scripts/seqGet_aws.sh → 
AWS S3/EFS results
```

### **Container Deployment**
```
deployment/docker/docker-compose.yml → 
Container execution → 
Mounted volume results
```

## 🛠️ Maintenance

### **Adding New Files**
- **Scripts**: Place in `scripts/` directory
- **Data**: Place in `data/` directory  
- **Documentation**: Place in `docs/` directory
- **Tests**: Place in `tests/` directory
- **Deployment**: Place in appropriate `deployment/` subdirectory

### **Version Control**
- All directories are version controlled except:
  - Large data files (>100MB)
  - Generated results
  - Temporary files
  - Container build artifacts

## 📊 Benefits of This Structure

### **Organization**
- ✅ **Logical grouping** of related files
- ✅ **Clear separation** of concerns
- ✅ **Easy navigation** for new users
- ✅ **Scalable structure** for project growth

### **Development**
- ✅ **Modular components** for easier maintenance
- ✅ **Separate test data** from production code
- ✅ **Clear deployment pathways**
- ✅ **Documentation co-located** with relevant code

### **Deployment**
- ✅ **Self-contained deployment** directory
- ✅ **Multiple deployment options** in one place
- ✅ **Complete documentation** for each approach
- ✅ **Easy CI/CD integration**

This organized structure supports both simple local usage and complex cloud deployments while maintaining clarity and ease of use.
