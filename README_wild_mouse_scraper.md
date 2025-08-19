# Wild Mouse Genomes Project Data Scraper

This script fetches all information and links from the Wild Mouse Genomes Project table at https://andrewparkermorgan.github.io/wmgp/#samples.

## Overview

The Wild Mouse Genomes Project aggregates whole-genome sequence data from wild house mice (_Mus musculus_) and related species. This Python script scrapes the sample table to extract:

- Sample metadata (ID, taxon, sex, location)
- BAM file URLs and index file URLs
- Accession numbers and ENA database links
- All associated metadata

## Files Created

1. **`fetch_wild_mouse_genomes.py`** - Main scraping script
2. **`requirements.txt`** - Python dependencies
3. **`wild_mouse_genomes_data.csv`** - Extracted sample data in CSV format
4. **`download_wild_mouse_bams.sh`** - Bash script to download all BAM files

## Installation

```bash
pip install -r requirements.txt
```

## Usage

```bash
python3 fetch_wild_mouse_genomes.py
```

## Output

### CSV Data (`wild_mouse_genomes_data.csv`)

Contains the following columns:
- `id`: Sample identifier
- `taxon`: Taxonomic classification (cas, dom, mus, spretus, spicilegus)
- `sex`: Sample sex (M/F/.)
- `country`: Country code (ISO 3166)
- `region`: Geographic region within country
- `locale`: 3-letter locale code
- `site`: Specific collection site
- `bam_url`: Direct link to BAM file on AWS S3
- `index_url`: Direct link to BAM index file
- `accession_numbers`: ENA/NCBI accession numbers (semicolon-separated)
- `accession_links`: Links to ENA database entries

### Download Script (`download_wild_mouse_bams.sh`)

Automatically generated bash script to download all BAM files:

```bash
chmod +x download_wild_mouse_bams.sh
./download_wild_mouse_bams.sh
```

**Warning**: This will download ~291 BAM files totaling several TB of data. Ensure you have sufficient storage space and bandwidth.

## Sample Statistics

Based on the most recent scrape:
- **Total samples**: 291
- **Species distribution**:
  - cas (_M. m. castaneus_): 84 samples
  - dom (_M. m. domesticus_): 120 samples  
  - mus (_M. m. musculus_): 78 samples
  - spicilegus (_M. spicilegus_): 1 sample
  - spretus (_M. spretus_): 8 samples

## Data Source Attribution

This data comes from multiple published studies. **Please cite the original publications** when using this data:

1. Halligan DL, et al. (2013) PLoS Genetics 9: e1003995
2. Davies RW (2015) PhD thesis, University of Oxford
3. Harr B, et al. (2016) Scientific Data 3: 160075
4. Phifer-Rixey M, et al. (2018) PLoS Genetics 14: e1007672
5. Payseur BA, et al. (2021) Molecular Biology and Evolution 38: 911-926
6. Fujiwara K, et al. (2022) Genome Biology and Evolution 14: evac068
7. Morgan AP, et al. (2022) Heredity 129: 183-194
8. Lawal RA, et al. (2022) Scientific Reports 12: 20866

## Reference Genome

All BAM files are aligned to **GRCm39/mm39** (the most recent mouse reference genome).

## Contact

For questions about the data provenance or reuse, contact the original data generators. For issues with this scraping script, create an issue in the repository.
