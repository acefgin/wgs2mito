# Data Directory

This directory contains sample datasets, test files, and metadata for the mitochondrial pipeline.

## 📁 Contents

### **Accession Lists**

#### `accession_lst.txt` (Updated naming)
**Purpose**: Main accession list for mitochondrial analysis
- **Format**: One SRR accession per line
- **Size**: Multiple samples for batch processing
- **Usage**: Main input for production runs

#### `srr_list.txt` (Legacy)
**Purpose**: Legacy SRR accession list for backwards compatibility
- **Format**: One SRR accession per line
- **Size**: Multiple samples for batch processing
- **Usage**: Compatible with original seqGet.sh script

#### Subspecies-Specific Lists (NEW)

#### `cas_accession_lst.txt`
**Purpose**: *Mus musculus castaneus* specific accessions
- **Format**: One SRR accession per line
- **Subspecies**: Southeast Asian house mouse samples
- **Usage**: `SUBSPECIES_REF=castaneus` alignment mode

#### `dom_accession_lst.txt` 
**Purpose**: *Mus musculus domesticus* specific accessions
- **Format**: One SRR accession per line
- **Subspecies**: Western European house mouse samples
- **Usage**: `SUBSPECIES_REF=domesticus` alignment mode

#### `test_srr_list.txt`
**Purpose**: Small test dataset for development and validation
- **Format**: One SRR accession per line  
- **Size**: 3-5 samples for quick testing
- **Usage**: Development and testing workflows

### **Metadata Files**

#### `wild_mouse_genomes_data.csv`
**Purpose**: Comprehensive metadata for wild mouse genome samples
- **Format**: CSV with headers
- **Columns**: Sample ID, species, location, sequencing info, etc.
- **Size**: Hundreds of samples with detailed metadata
- **Usage**: Wild mouse specific analyses and downloads

## 🚀 Quick Usage

### **Basic Pipeline Testing**
```bash
# Quick test with single sample
cd ../scripts
./seqGet.sh ../data/test_srr.txt

# Small batch test
./seqGet.sh ../data/test_srr_list.txt

# Production run
./seqGet.sh ../data/srr_list.txt
```

### **Wild Mouse Analysis**
```bash
# Use metadata for targeted downloads
cd ../scripts
./download_wild_mouse_bams.sh ../data/wild_mouse_genomes_data.csv
```

## 📋 File Formats

### **SRR List Format**
```
SRR13735263
SRR13735264
SRR13735265
# Comments start with #
```

### **CSV Metadata Format**
```csv
sample_id,species,location,platform,run_accession,study_accession
Sample1,Mus musculus,Germany,Illumina,SRR123456,SRP123456
Sample2,Mus musculus,France,Illumina,SRR123457,SRP123456
```

## 🔧 Creating Custom Datasets

### **SRR Lists**
```bash
# Create custom SRR list
echo "SRR13735263" > my_samples.txt
echo "SRR13735264" >> my_samples.txt

# Validate SRR format
grep -E "^[SED]RR[0-9]+$" my_samples.txt
```

### **From SRA Search**
```bash
# Search SRA and extract accessions
esearch -db sra -query "mitochondrion AND mouse" | \
efetch -format runinfo | \
cut -d',' -f1 | grep SRR > mouse_mito_srrs.txt
```

### **From BioProject**
```bash
# Get all runs from a BioProject
esearch -db sra -query "PRJNA123456" | \
efetch -format runinfo | \
cut -d',' -f1 | grep SRR > bioproject_srrs.txt
```

## 📊 Sample Information

### **Test Datasets**

#### `test_srr.txt` - Single Sample
- **SRR**: SRR13735263
- **Species**: Mus musculus
- **Size**: ~2GB
- **Description**: High-quality mouse mitochondrial data

#### `test_srr_list.txt` - Small Batch
- **Samples**: 3-5 representative mouse samples
- **Total Size**: ~10GB
- **Purpose**: Pipeline validation and testing

#### `srr_list.txt` - Production Set
- **Samples**: 20+ diverse samples
- **Total Size**: ~50GB
- **Purpose**: Production analysis and benchmarking

### **Wild Mouse Metadata**
- **Total Samples**: 292 samples
- **Species**: Various Mus species and subspecies
- **Geographic Range**: Global wild mouse populations
- **Data Types**: WGS, targeted sequencing
- **Platforms**: Illumina, PacBio, Oxford Nanopore

## 🔍 Data Validation

### **SRR List Validation**
```bash
# Check SRR format
grep -v "^#" srr_list.txt | grep -E "^[SED]RR[0-9]+$" | wc -l

# Validate SRR existence (requires SRA tools)
while read srr; do
    [[ "$srr" =~ ^# ]] && continue
    sra-stat --quick "$srr" && echo "$srr: OK" || echo "$srr: FAILED"
done < srr_list.txt
```

### **CSV Validation**
```bash
# Check CSV structure
head -1 wild_mouse_genomes_data.csv  # Headers
tail -n +2 wild_mouse_genomes_data.csv | wc -l  # Data rows

# Validate required columns
csvstat wild_mouse_genomes_data.csv --names
```

## 📝 Data Sources

### **SRA Database**
- **URL**: https://www.ncbi.nlm.nih.gov/sra
- **Search**: Mitochondrial, mouse, rodent studies
- **Selection Criteria**: High quality, public availability

### **Wild Mouse Genomes**
- **Project**: Wild mouse genomics initiatives
- **Data**: Population genomics studies
- **Quality**: Curated high-quality samples

## 🛠️ Data Management

### **Storage Considerations**
- **SRR Processing**: 2-5GB per sample
- **Temporary Space**: 2x final output size
- **Results Storage**: ~500MB per sample
- **Metadata**: Minimal space requirements

### **Cleanup**
```bash
# Remove large temporary files after processing
find . -name "*.tmp" -size +100M -delete

# Compress old results
find ../results -name "*.bam" -mtime +30 -exec gzip {} \;
```

### **Backup Strategy**
```bash
# Backup important lists
cp srr_list.txt srr_list_backup_$(date +%Y%m%d).txt

# Version control for metadata
git add wild_mouse_genomes_data.csv
git commit -m "Updated wild mouse metadata"
```

## 📚 Related Documentation

- **Pipeline Usage**: [`../scripts/README.md`](../scripts/README.md)
- **Quick Setup**: [`../docs/QUICK_SETUP.md`](../docs/QUICK_SETUP.md)
- **Wild Mouse Scraper**: [`../docs/README_wild_mouse_scraper.md`](../docs/README_wild_mouse_scraper.md)

## 🤝 Contributing Data

When adding new datasets:

1. **Validate format**: Ensure proper SRR/CSV format
2. **Test thoroughly**: Run with small samples first
3. **Document source**: Add comments about data origin
4. **Update README**: Document new datasets here
5. **Consider size**: Large files should be stored externally
