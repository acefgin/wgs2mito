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

## 🔄 How the Pipeline Works

The pipeline uses a sophisticated three-phase approach to extract mitochondrial DNA sequences with maximum efficiency and accuracy.

### 🧠 Intelligent Processing Strategy

The pipeline automatically chooses the best approach for each sample:

```
Phase 1: Scan & Classify →
Phase 2: Process "Aligned" Samples →
Phase 3: Process "Non-aligned" Samples →
Results!
```

### 📋 Three-Phase Processing

#### **Phase 1: Sample Classification**
- Scans each SRR accession to check if alignment data already exists
- Separates samples into two groups:
  - **"Aligned"**: Have existing alignment data (faster processing)
  - **"Non-aligned"**: Need full download and alignment (slower but complete)

#### **Phase 2: Process Aligned Samples**
For samples with existing alignments:
1. Use `sam-dump --aligned-region` to extract mitochondrial reads
2. Realign to subspecies-specific reference for accuracy
3. Filter and process aligned reads
4. Generate BAM and FASTA outputs

#### **Phase 3: Process Non-aligned Samples** 
For samples without alignments:
1. Stream download with `fasterq-dump`
2. Real-time alignment using `minimap2`
3. Filter mitochondrial reads during alignment
4. Generate BAM and FASTA outputs

### 🎯 Two Processing Modes

#### **Alignment Mode (Default - Recommended)**
```bash
ENABLE_ALIGNMENT_MODE=true  # Default setting
```
**What it does:**
- Aligns all reads to subspecies-specific mouse references
- Automatic subspecies detection (musculus, castaneus, domesticus)
- Better quality control and accuracy
- Ready for variant calling and detailed analysis

**Processing flow:**
```
SRR Input → Check alignment data → 
├─ Has alignments: sam-dump + realign to subspecies reference
└─ No alignments: fasterq-dump + streaming alignment
→ Quality filtering → BAM + FASTA output
```

**Time:** 10-30 minutes per sample  
**Best for:** Research, variant analysis, population genetics

#### **Alignment-Free Mode (Fast)**
```bash
ENABLE_ALIGNMENT_MODE=false
```
**What it does:**
- Extracts sequences without realignment
- Uses existing alignments when available
- Faster processing with reduced accuracy
- Good for preliminary analysis

**Processing flow:**
```
SRR Input → Check alignment data →
├─ Has alignments: sam-dump --aligned-region (preserve original)
└─ No alignments: fasterq-dump → direct FASTA conversion
→ BAM + FASTA output
```

**Time:** 5-15 minutes per sample  
**Best for:** Quick extraction, preliminary screening

### 🔧 Adaptive Strategies

#### **Alignment Mode Strategies:**
- **Adaptive (Default)**: Try sam-dump first, fallback to streaming alignment
- **Streaming**: Direct fasterq-dump + real-time alignment

#### **Intelligent Fallbacks:**
- If subspecies reference missing → use default reference
- If aligner unavailable → automatic fallback to alignment-free mode
- If sam-dump fails → fallback to streaming methods
- Multiple region attempts (chrM, MT) for maximum compatibility

### 🚀 Performance Features

#### **Parallel Processing:**
- Processes multiple samples simultaneously
- Configurable job count: `PARALLEL_JOBS=8`
- Real-time progress monitoring
- Thread-safe counter management

#### **AWS Optimization:**
- Direct S3 access to SRA data: `s3://sra-pub-run-odp/`
- Mounted volume caching for better performance
- Streaming processing to minimize storage usage

#### **Smart Resource Management:**
- Automatic temp directory setup on large storage
- Process-specific cache directories
- Comprehensive cleanup on completion or failure

### 🔬 Technical Implementation Details

#### **Subspecies Reference Selection:**
The pipeline automatically selects the most appropriate mouse reference genome:

```bash
# Automatic detection from sample names
SUBSPECIES_REF=auto          # Default - detects from SRR metadata
SUBSPECIES_REF=musculus      # M.m.musculus (lab mice)
SUBSPECIES_REF=castaneus     # M.m.castaneus (Southeast Asian)
SUBSPECIES_REF=domesticus    # M.m.domesticus (Western European)
```

#### **Alignment Strategies:**

**1. Adaptive Mode (Default):**
```bash
ALIGNMENT_MODE=adaptive
```
- First attempts: `sam-dump --aligned-region chrM/MT`
- Extract existing alignments → convert to FASTQ → realign to subspecies reference
- Fallback: Direct streaming alignment if sam-dump fails

**2. Streaming Mode:**
```bash
ALIGNMENT_MODE=streaming  
```
- Direct: `fasterq-dump --stdout | minimap2 | samtools view`
- Real-time processing without intermediate files
- Lower storage requirements

#### **Quality Control Pipeline:**
1. **Read Filtering**: Remove unmapped reads (`samtools view -F 4`)
2. **Region Filtering**: Extract mitochondrial regions only
3. **Sorting & Indexing**: Create sorted BAM with index
4. **Sequence Extraction**: Convert to FASTA with consistent naming

#### **Error Handling & Recovery:**
- **Multiple region attempts**: Try both `chrM` and `MT` region names
- **Tool availability checks**: Automatic fallbacks when tools are missing
- **Process monitoring**: Real-time progress tracking with stall detection
- **Cleanup on failure**: Remove partial files, preserve successful results

#### **Output File Structure:**
```
results/
├── bam/
│   ├── SRR123456_mito.bam          # Sorted, indexed BAM
│   └── SRR123456_mito.bam.bai      # BAM index
├── mito_fasta/
│   └── SRR123456.fasta  # Mitochondrial sequences
├── processing_success.log          # Success log
└── processing_errors.log          # Error log
```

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

### 📈 Monitoring Pipeline Progress

#### **Real-time Progress Tracking:**
The pipeline provides detailed progress information:

```bash
# Sequential processing shows:
[Job 1] Processing SRR123456 (aligned 1/5, total 1)
  ● Extracting & aligning mitochondrial reads using sam-dump + alignment approach
  Progress: 2.3MB ✓ (growing)
  ✓ Successfully extracted 1,247 mitochondrial reads

# Parallel processing shows:
Status: ✓ 3 | ✗ 0 | ⟳ 2 active | Time: 5m 23s
  Job 1: SRR123456 → sam-dump + alignment → sample.bam (2.3MB)
  Job 2: SRR789012 → fasterq-dump + alignment → starting...
```

#### **Log File Details:**
- **Success Log**: Timestamps, processing modes, read counts
- **Error Log**: Detailed error messages, troubleshooting info
- **Individual Job Logs**: For parallel processing debugging

### 🔍 Pipeline Decision Logic

The pipeline makes intelligent decisions based on data availability:

```
For each SRR accession:
├─ Check: Does alignment data exist?
│  ├─ YES → "Aligned" group → Use sam-dump (Phase 2)
│  └─ NO → "Non-aligned" group → Use fasterq-dump (Phase 3)
│
├─ Check: Is alignment mode enabled?
│  ├─ YES → Align to subspecies reference
│  └─ NO → Extract sequences directly (faster)
│
├─ Check: Which subspecies reference?
│  ├─ Auto → Detect from sample name/metadata
│  └─ Manual → Use specified reference
│
└─ Check: Which alignment strategy?
   ├─ Adaptive → Try sam-dump first, fallback to streaming
   └─ Streaming → Direct fasterq-dump + minimap2
```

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