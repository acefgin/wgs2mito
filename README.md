# Rodent Mitochondrial Sequence Pipeline

A smart tool that extracts mitochondrial DNA sequences from sequencing data in the cloud or on your computer.

## 🧬 What It Does

This pipeline downloads sequencing data from public databases and pulls out just the mitochondrial DNA parts. It's designed for studying mouse genetics but works with other rodents too.

### ✨ Key Features

- **Smart Processing**: Automatically picks the best method for your data
- **Mouse Subspecies Support**: Works with different mouse types (lab mice, wild mice, etc.)
- **Fast & Efficient**: Only downloads what you need, not whole genome files
- **Cloud Ready**: Runs on your computer or AWS cloud
- **Easy to Use**: Simple commands, detailed logs

## 🚀 Quick Start

### Option 1: Use Docker with Aliases (Easiest)
```bash
# 1. Get the code
git clone https://github.com/your-repo/rodent_mt_seq
cd rodent_mt_seq

# 2. Build container
cd deployment/
docker build -t mito-pipeline-aws -f docker/Dockerfile .

# 3. Create results folder
sudo mkdir -p /mnt/data/results
sudo chmod 777 /mnt/data/results

# 4. Load convenient aliases
source deployment/docker/mito-aliases.sh

# 5. Start default run
mito-run

# 6. Monitor progress:
mito-logs

# 7. Check results:
mito-fasta
```

### Option 2: Use Docker (Full Command)
```bash
# If you prefer the full command without aliases
docker run -d \
  -v $(pwd)/data:/data \
  -v /mnt/data/results:/pipeline/results:rw \
  -e PARALLEL_JOBS=8 \
  -e THREADS_PER_JOB=1 \
  mito-pipeline-aws process /data/accession_lst.txt
```

### Option 3: Install Locally
```bash
# 1. Install tools
sudo apt install samtools bcftools minimap2 sra-tools parallel

# 2. Get the code and run
git clone https://github.com/your-repo/rodent_mt_seq
cd rodent_mt_seq
./scripts/seqGet.sh data/test_accession_lst.txt
```

## 📁 What's Inside

```
rodent_mt_seq/
├── scripts/              # Main processing scripts
├── data/                 # Sample data files
├── reference/            # Mouse reference genomes
├── deployment/           # Docker and AWS setup
└── docs/                 # Help documentation
```

## 🔄 How It Works

```
Your sample list (accession list) →
Download sequencing data →
Find mitochondrial reads →
Align to mouse reference →
Create FASTA sequences →
Done!
```

### Two Processing Modes

**Default Mode (Recommended)**
- Aligns reads to subspecies-specific mouse references
- Better for genetic analysis and finding variants
- Takes 10-30 minutes per sample

**Fast Mode** 
- Just extracts sequences without alignment
- Faster but less detailed
- Takes 5-15 minutes per sample

## ⚙️ Configuration

### Using Aliases (After running `source deployment/docker/mito-aliases.sh`)
```bash
# Default processing
mito-run

# Process custom file
mito-run-file /data/my_samples.txt

# Interactive mode
mito-interactive

# Fast mode (no alignment)
mito-run-fast

# Monitor and check results
mito-logs              # View processing logs
mito-status            # Check running containers
mito-fasta             # List output files
mito-stop              # Stop all processing
```

### Manual Settings (Without Aliases)
```bash
# Use fast mode
ENABLE_ALIGNMENT_MODE=false ./scripts/seqGet_aws.sh your_samples.txt

# Process specific mouse subspecies
SUBSPECIES_REF=castaneus ./scripts/seqGet_aws.sh your_samples.txt

# Change number of parallel jobs
PARALLEL_JOBS=4 ./scripts/seqGet_aws.sh your_samples.txt
```

### Mouse Subspecies Options
- **auto** - Automatically detect from sample names (default)
- **musculus** - Lab mice (*Mus musculus musculus*)
- **castaneus** - Southeast Asian mice (*M. m. castaneus*)
- **domesticus** - Western European mice (*M. m. domesticus*)

## 📊 What You Get

After processing, you'll find:
- **FASTA files**: `results/mito_fasta/{sample}_mito_sequences.fasta`
- **BAM files**: `results/bam/{sample}_mito.bam` (aligned reads)
- **Logs**: `results/processing_success.log` and `processing_errors.log`

## 🛠 Common Problems & Solutions

### "Tool not found" errors
```bash
# Check what's installed
which samtools minimap2 sam-dump

# Install missing tools
sudo apt install samtools bcftools minimap2 sra-tools
```

### Out of memory
```bash
# Use fewer parallel jobs
PARALLEL_JOBS=2 ./scripts/seqGet_aws.sh your_samples.txt

# Or use fast mode
ENABLE_ALIGNMENT_MODE=false ./scripts/seqGet_aws.sh your_samples.txt
```

### Download failures
```bash
# Check internet connection
curl -I https://sra-pub-run-odp.s3.amazonaws.com/

# Check SRA tools setup
vdb-config --report
```

## 🔬 Scientific Use

This pipeline is good for:
- Studying mitochondrial DNA in mouse populations
- Comparing genetic differences between mouse subspecies
- Quality control of sequencing data
- Preparing data for downstream analysis

## 📚 More Documentation

- **[Quick Setup Guide](docs/QUICK_SETUP.md)** - Detailed installation
- **[AWS Deployment](deployment/README.md)** - Run in the cloud
- **[Docker Guide](deployment/docker/README.md)** - Container usage
- **[Project Structure](PROJECT_STRUCTURE.md)** - What each file does

## 🤝 Getting Help

1. **Check the logs**: Look in `results/processing_errors.log`
2. **Start small**: Try with `data/test_accession_lst.txt` first
3. **Read the docs**: Each folder has its own README
4. **Open an issue**: Use GitHub for bugs or questions

## 📄 License & Citation

This project is open source. If you use it in research, please cite:
- SRA Toolkit (NCBI)
- SAMtools (Li et al. 2009)
- minimap2 (Li 2018)

---

🧬 **Ready to start?** Try the [Quick Setup Guide](docs/QUICK_SETUP.md) or jump straight to processing with Docker!