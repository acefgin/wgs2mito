# SRA BioProject Fetcher

A generic Python script to fetch SRA run accessions from any NCBI BioProject and filter them by target strains.

## Quick Start

```bash
# Basic usage with strain list
python fetch_bioproject_sra.py --bioproject PRJNA344413 --strains FRA18,GBR11,KHM07

# Use configuration file (recommended)
python fetch_bioproject_sra.py --config example_config.yaml

# Load strains from file
python fetch_bioproject_sra.py --bioproject PRJNA344413 --strains-file strains.txt
```

## Files

- **`fetch_bioproject_sra.py`** - Main generic script
- **`example_config.yaml`** - Example configuration file for PRJNA344413
- **`strains.txt`** - Example strains file
- **`srrs.txt`** - Your main SRA accessions file (updated with wild type data)

## Usage Options

### 1. Command Line Arguments

```bash
python fetch_bioproject_sra.py \
    --bioproject PRJNA344413 \
    --strains FRA18,GBR11,KHM07,NLD21 \
    --output results.txt \
    --detailed \
    --max-per-strain 3
```

### 2. Configuration File (Recommended)

Create a YAML configuration file:

```yaml
bioproject: PRJNA344413
strains:
  - FRA18
  - GBR11
  - KHM07
strain_locations:
  FRA18: "LePuy, France"
  GBR11: "Liverpool, England"
max_per_strain: 5
detailed: true
output: "results.txt"
```

Then run:
```bash
python fetch_bioproject_sra.py --config your_config.yaml
```

### 3. Strains File

Create a text file with strain names (one per line):

```
# strains.txt
FRA18
GBR11
KHM07
# Comments start with #
```

Then run:
```bash
python fetch_bioproject_sra.py --bioproject PRJNA344413 --strains-file strains.txt
```

## Configuration Options

| Option | Type | Description |
|--------|------|-------------|
| `bioproject` | string | BioProject accession (e.g., PRJNA344413) |
| `strains` | list | List of strain names to search for |
| `strain_locations` | dict | Optional geographic locations for strains |
| `strain_patterns` | dict | Optional custom regex patterns for strain matching |
| `output` | string | Output file name (default: sra_accessions.txt) |
| `max_per_strain` | int | Maximum accessions per strain |
| `detailed` | bool | Include detailed information in output |
| `max_retries` | int | Maximum API retry attempts (default: 3) |
| `delay` | float | Delay between API calls in seconds (default: 1) |

## Advanced Features

### Custom Strain Patterns

For complex strain naming, you can define custom regex patterns:

```yaml
strain_patterns:
  FRA18: "FRA.?18|France.?18"
  ALK20: "A[EL]K.?20|Aleutian.?20"
```

### Output Formats

The script supports two output formats:

**Basic format:**
```
# FRA18 (2 accessions) - LePuy, France
SRR6200087    # WGS of Rattus norvegicus: FRA18
SRR4293914    # ddRAD-Seq of Rattus norvegicus: FRA18
```

**Detailed format** (with `--detailed` or `detailed: true`):
```
# FRA18 (2 accessions) - LePuy, France
SRR6200087    # WGS - WGS of Rattus norvegicus: FRA18
SRR4293914    # OTHER - ddRAD-Seq of Rattus norvegicus: FRA18
```

## Example Use Cases

### 1. Rattus norvegicus Wild Types (PRJNA344413)

```bash
python fetch_bioproject_sra.py --config example_config.yaml
```

### 2. Custom BioProject

```bash
python fetch_bioproject_sra.py \
    --bioproject PRJNA123456 \
    --strains strain1,strain2,strain3 \
    --output custom_results.txt \
    --detailed
```

### 3. Large Strain List

```bash
# Create strains.txt with 50+ strains
python fetch_bioproject_sra.py \
    --bioproject PRJNA123456 \
    --strains-file large_strains_list.txt \
    --max-per-strain 2
```

## Dependencies

The script requires:
- Python 3.6+
- `requests` library
- `pyyaml` library (for YAML config files)

Install dependencies:
```bash
pip install requests pyyaml
```

## Error Handling

The script includes robust error handling:
- Automatic retries for API failures
- Graceful handling of missing strains
- Clear error messages for configuration issues
- Network timeout protection

## Output Summary

The script provides a comprehensive summary:

```
Results written to: results.txt
Total accessions found: 17

Summary by strain:
  FRA18: 2 accessions ✓
  GBR11: 2 accessions ✓
  KHM07: 0 accessions ✗

Data types found:
  WGS: 10 accessions
  OTHER: 7 accessions
```

## Tips

1. **Use configuration files** for complex setups with many strains
2. **Set appropriate delays** (`--delay`) to be respectful to NCBI servers
3. **Use `--max-per-strain`** to limit results for large datasets
4. **Include strain locations** in config for better organization
5. **Test with a small subset** of strains first for new BioProjects

## Troubleshooting

### Common Issues

1. **No results found**: Check if the BioProject ID is correct
2. **Strain not found**: Verify strain names match exactly (case-sensitive)
3. **API timeouts**: Increase `--delay` or `--max-retries`
4. **YAML errors**: Check indentation in configuration files

### Getting Help

```bash
python fetch_bioproject_sra.py --help
```