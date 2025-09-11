# Rodent Mitochondrial Sequence Pipeline

A validated tool for extracting mitochondrial DNA sequences from SRA datasets with subspecies-specific processing and container deployment.

## 🧬 What It Does

Efficiently extracts mitochondrial sequences from public SRA databases using streaming techniques, optimized for mouse genomics research with subspecies-specific references.

### ✨ Key Features

- **Subspecies Support**: Automatic processing for M.m.musculus, M.m.castaneus, M.m.domesticus
- **Container Ready**: Simple Docker deployment with convenient aliases
- **High Performance**: Optimized for NVMe storage with parallel processing
- **Background Processing**: Reliable execution with comprehensive logging
- **Google Drive Integration**: Optional cloud backup of results
- **Bandwidth Efficient**: Streaming techniques minimize download requirements

## 🚀 Quick Start

### Container Deployment (Recommended)

```bash
# 1. Build container
cd deployment/
docker build -t mito-pipeline .

# 2. Load convenient aliases
source docker/mito-aliases.sh

# 3. Process your data
mito-run                        # Default processing
mito-run-file srrs.txt          # Custom file
mito-run-mus                    # M.m.musculus subspecies
mito-run-cas castaneus_list.txt # M.m.castaneus subspecies
mito-run-dom domesticus.txt     # M.m.domesticus subspecies

# 4. Monitor and check results
mito-logs                       # View logs
mito-results                    # List results in /mnt/data/mt_results/
mito-consensus                  # List consensus files
```

### Direct Script Usage

```bash
# Background processing (recommended)

./scripts/mt_launcher.sh ./scripts/srrs.txt ./reference/NC_010339.1\ M.m.musculus.fasta /mnt/data/results/


# Batch processing
./scripts/mt_coordinator.sh ./scripts/srrs.txt ./reference/NC_010339.1\ M.m.musculus.fasta /mnt/data/results/ --threads 4 --jobs 2

# Single sample processing
./scripts/mt_processor.sh SRR123456 ./reference/NC_010339.1\ M.m.musculus.fasta /mnt/data/results/ 4
```

## 🧬 Mouse Subspecies Support

| Command | Reference | Subspecies | Description |
|---------|-----------|------------|-------------|
| `mito-run-mus` | NC_010339.1 | M.m.musculus | Laboratory mouse |
| `mito-run-cas` | NC_012387.1 | M.m.castaneus | Southeast Asian house mouse |
| `mito-run-dom` | NC_006914.1 | M.m.domesticus | Western European house mouse |

## 📁 Project Structure

```
rodent_mt_seq/
├── data/                       # Sample accession lists
├── reference/                  # Mouse subspecies references  
├── scripts/                    # Core validated pipeline
└── deployment/                 # Container deployment
```

## 📊 Output Files

Results are stored in `/mnt/data/mt_results/`:

```
results/
├── consensus/              # Final consensus FASTA files
├── vcf/                   # Variant calling files
├── logs/                  # Processing logs
├── *.depth.tsv           # Depth analysis files
└── run_summary.tsv       # Batch processing summary
```

## ⚙️ Configuration

### Environment Variables
```bash
PARALLEL_JOBS=2            # Number of parallel jobs
THREADS_PER_JOB=4          # Threads per job
ENABLE_GDRIVE=true         # Enable Google Drive upload
AUTO_UPLOAD=true           # Auto-upload without prompting
```

### Performance Options
```bash
# High performance (more resources)
./scripts/mt_launcher.sh srrs.txt reference.fasta /mnt/data/results/ --threads 8 --jobs 4

# Conservative (fewer resources)  
./scripts/mt_launcher.sh srrs.txt reference.fasta /mnt/data/results/ --threads 2 --jobs 1
```

## 🔧 Utilities

### Check Alignment Data
```bash
# Check if SRR accessions have pre-aligned data
./scripts/check_alignment_data.sh -f srrs.txt -o alignment_report.csv
```

### Google Drive Upload
```bash
# Upload results to Google Drive
./scripts/gdrive_upload.sh /mnt/data/results/
```

## 🛠️ Installation

### System Requirements
```bash
# Install dependencies
sudo apt install samtools bcftools minimap2 sra-tools parallel docker.io
```

### Setup Data Directory
```bash
# Create /mnt/data directory with proper permissions
sudo mkdir -p /mnt/data
sudo chown $USER:$USER /mnt/data
sudo chmod 755 /mnt/data

```

### Container Setup
```bash
# Build container
cd deployment/
docker build -t mito-pipeline .

# Load aliases for convenience
source docker/mito-aliases.sh
```

## 📈 Performance

- **Processing Time**: 15-45 minutes per sample
- **Storage**: Optimized for /mnt/data NVMe storage
- **Parallel Processing**: Configurable job count
- **Memory Usage**: ~8GB per job
- **Success Rate**: 95%+ with robust error handling

## 🔍 Troubleshooting

### Common Solutions
```bash
# Check dependencies
which samtools minimap2 sam-dump

# Monitor processing
tail -f mt_batch_*.log

# Check results
ls -la /mnt/data/mt_results/

# Debug single sample
./scripts/mt_processor.sh SRR123456 reference.fasta output/ 1
```

## 📚 Documentation

- **[PROJECT_STRUCTURE.md](PROJECT_STRUCTURE.md)** - Project organization
- **[GDRIVE_INIT_GUIDE.md](GDRIVE_INIT_GUIDE.md)** - Google Drive setup
- **[deployment/README.md](deployment/README.md)** - Container deployment
- **[scripts/README.md](scripts/README.md)** - Core scripts documentation

---

🧬 **Ready to start?** Use `mito-run-mus` for M.m.musculus processing or `mito-run-cas` for M.m.castaneus analysis!