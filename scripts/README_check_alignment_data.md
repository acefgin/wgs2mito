# SRA Alignment Data Checker

The `check_alignment_data.sh` script is a helper tool to quickly examine whether SRA accessions have pre-aligned data available. It analyzes NCBI data access pages to detect the presence of alignment files (BAM, CRAM, SAM) and generates comprehensive reports.

## Features

- **Single or batch processing**: Check individual accessions or process lists from files
- **Comprehensive detection**: Identifies multiple alignment file formats (BAM, CRAM, SAM)
- **S3 URL discovery**: Counts and identifies S3 URLs for potential direct access
- **CSV output**: Generates structured reports for further analysis
- **Robust error handling**: Handles network timeouts and parsing errors gracefully
- **NCBI-friendly**: Includes delays between requests to respect server resources

## Usage Examples

### Check a single accession
```bash
./check_alignment_data.sh SRR123456
```

### Check multiple accessions
```bash
./check_alignment_data.sh SRR123456 SRR789012 SRR345678
```

### Process accessions from a file
```bash
./check_alignment_data.sh -f my_accessions.txt
```

### Save report to CSV file
```bash
./check_alignment_data.sh -f my_accessions.txt -o alignment_report.csv
```

### Use custom timeout
```bash
./check_alignment_data.sh -t 60 -f my_accessions.txt -o report.csv
```

## Input File Format

Input files should contain one accession per line. Lines starting with `#` are treated as comments and ignored:

```
# Mouse mitochondrial samples
SRR123456
SRR789012
# SRR345678  # This line is ignored
SRR999999
```

## Output Format

The script generates CSV output with the following columns:

- **accession**: SRA accession ID
- **has_alignment_data**: yes/no/unknown
- **original_format**: true/false (presence of "Original format" section)
- **alignment_files**: detected file types (BAM,CRAM,SAM,etc.)
- **s3_urls_count**: number of S3 URLs found
- **check_time**: timestamp of check
- **notes**: additional information or error messages

### Example Output
```csv
accession,has_alignment_data,original_format,alignment_files,s3_urls_count,check_time,notes
SRR8426357,no,false,,0,2025-01-15 14:30:22,No alignment data indicators found
SRR8426358,yes,true,BAM,3,2025-01-15 14:30:25,Both original format section and alignment files found
SRR1234567,unknown,false,,0,2025-01-15 14:30:28,Failed to fetch data access page
```

## Integration with mt_pipeline.sh

This script uses the same detection logic as the `check_data_access_page()` function in `mt_pipeline.sh`, ensuring consistency between the alignment checker and the main processing pipeline.

## Dependencies

- **curl**: For downloading NCBI data access pages
- **grep, sed, awk**: Standard Unix text processing tools
- **timeout**: For managing request timeouts

## Performance Notes

- Each accession requires one HTTP request to NCBI
- Default timeout is 30 seconds per request
- Includes 0.5-second delays between requests to be respectful to NCBI servers
- Processing time scales linearly with the number of accessions

## Error Handling

The script handles various error conditions:

- **Network timeouts**: Marked as "unknown" with appropriate notes
- **Empty responses**: Detected and reported
- **Invalid accessions**: Will result in "unknown" status
- **Server errors**: Gracefully handled with fallback messages

## Files

- `check_alignment_data.sh`: Main script
- `example_accessions.txt`: Example input file with sample accessions
- `example_report.csv`: Sample output from running the script

## Related Scripts

- `mt_pipeline.sh`: Main mitochondrial genome processing pipeline
- `mt_batch.sh`: Batch processing wrapper for multiple accessions
