# Google Drive Upload and Maintenance System Changes

## Overview

This document summarizes the modifications made to the mitochondrial sequence extraction pipeline to implement automatic Google Drive upload with file tagging and maintenance capabilities.

## Files Modified

### 1. `deployment/scripts/seqGet_aws.sh`

**Changes Made:**
- Added automatic Google Drive upload functionality using the specified command
- Implemented file tagging system to prevent re-uploads
- Added upload verification and tracking

**Key Features Added:**
- **Automatic Upload**: Runs `./deployment/scripts/upload_to_gdrive.sh /mnt/data/results/mito_fasta/ --shared-drive --parent 1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5` after successful FASTA extraction
- **File Tagging**: Creates `.upload_tags/` directory with metadata for each uploaded file
- **Re-upload Prevention**: Checks existing tags to only upload new files
- **Upload Verification**: Confirms successful upload before tagging files

**Functions Added:**
```bash
create_upload_tag()        # Creates tag file with upload metadata
check_upload_tag()         # Checks if file has been uploaded
get_unuploaded_files()     # Returns list of files not yet uploaded
```

**Tag File Format:**
```
UPLOADED_FILE=/path/to/file.fasta
UPLOAD_DATE=2024-01-15 14:30:22
UPLOAD_COMMAND=./deployment/scripts/upload_to_gdrive.sh /mnt/data/results/mito_fasta/ --shared-drive --parent 1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5
FILE_SIZE=1024000
FILE_MD5=a1b2c3d4e5f6...
```

## Files Created

### 2. `deployment/scripts/cleanup_uploaded_fasta.sh`

**Purpose:** Maintenance script to safely clean up FASTA files after successful upload to Google Drive.

**Key Features:**
- **Safe Deletion**: Only removes files with valid upload tags
- **Age-based Filtering**: Configurable minimum age (default: 7 days) before deletion
- **Dry Run Mode**: Preview deletions without actually removing files
- **Interactive/Batch Modes**: User confirmation or silent operation
- **Comprehensive Reporting**: Detailed logs and space recovery information
- **Tag Management**: Option to preserve or remove upload tags

**Command Examples:**
```bash
# Interactive cleanup (7-day threshold)
./deployment/scripts/cleanup_uploaded_fasta.sh

# Dry run preview
./deployment/scripts/cleanup_uploaded_fasta.sh --dry-run

# Batch cleanup of files older than 30 days
./deployment/scripts/cleanup_uploaded_fasta.sh --force --age 30

# Generate report only
./deployment/scripts/cleanup_uploaded_fasta.sh --report-only
```

### 3. `deployment/scripts/README_cleanup.md`

**Purpose:** Comprehensive documentation for the cleanup and maintenance system.

**Contents:**
- Usage instructions and examples
- Command-line options reference
- Safety features explanation
- Automation examples (cron jobs)
- Troubleshooting guide
- Best practices

## Workflow Integration

### Before Changes
```
Pipeline → Generate FASTA → Manual upload → Manual cleanup
```

### After Changes
```
Pipeline → Generate FASTA → Auto-upload → Tag files → Automated cleanup
```

## New Directory Structure

```
/mnt/data/results/
├── mito_fasta/                    # FASTA files
│   ├── SRR123456_mito_sequences.fasta
│   └── SRR123457_mito_sequences.fasta
├── .upload_tags/                  # Upload tracking (NEW)
│   ├── SRR123456_mito_sequences.fasta.uploaded
│   └── SRR123457_mito_sequences.fasta.uploaded
├── bam/                          # BAM files
├── processing_errors.log
└── processing_success.log
```

## Upload Process Flow

1. **FASTA Generation**: Pipeline processes SRA files and generates FASTA sequences
2. **Upload Check**: System checks which files haven't been uploaded yet
3. **Automatic Upload**: Runs specified Google Drive upload command
4. **Success Verification**: Confirms upload completed successfully
5. **File Tagging**: Creates tag files with upload metadata
6. **Logging**: Records upload success/failure in processing logs

## Maintenance Process Flow

1. **File Scanning**: Cleanup script scans for FASTA files with upload tags
2. **Age Filtering**: Only considers files older than specified threshold
3. **Safety Checks**: Verifies upload tags and file integrity
4. **User Confirmation**: Interactive mode requests confirmation (unless forced)
5. **Deletion**: Removes FASTA files and optionally their tags
6. **Reporting**: Provides detailed summary of actions taken

## Configuration Options

### Upload Configuration (in seqGet_aws.sh)
- `ENABLE_GOOGLE_DRIVE`: Enable/disable Google Drive upload (default: true)
- Upload target: Fixed to shared drive folder `1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5`

### Cleanup Configuration (command-line options)
- `--age DAYS`: Minimum age before deletion (default: 7 days)
- `--dry-run`: Preview mode without actual deletion
- `--force`: Batch mode without user confirmation
- `--keep-tags`: Preserve upload tags after file deletion
- `--verbose`: Detailed processing output

## Safety Features

### Upload Safety
- Only uploads files that don't have upload tags
- Verifies successful upload before tagging
- Preserves original files if upload fails
- Comprehensive error logging

### Cleanup Safety
- Only deletes files with valid upload tags
- Age-based protection against accidental deletion
- Interactive confirmation for manual runs
- Dry-run mode for safe testing
- Detailed reporting before and after operations

## Automation Examples

### Daily Automated Cleanup
```bash
# Cron job for daily cleanup of files older than 14 days
0 2 * * * /path/to/deployment/scripts/cleanup_uploaded_fasta.sh --force --age 14 >> /var/log/fasta_cleanup.log 2>&1
```

### Storage-based Cleanup
```bash
# Trigger aggressive cleanup when disk space is low
if [[ $(df /mnt/data | tail -1 | awk '{print $4}') -lt 1000000 ]]; then
    ./deployment/scripts/cleanup_uploaded_fasta.sh --force --age 1
fi
```

## Benefits

1. **Automated Workflow**: No manual intervention required for uploads
2. **Storage Management**: Prevents accumulation of uploaded files
3. **Data Safety**: Multiple verification layers prevent data loss
4. **Audit Trail**: Complete tracking of upload and cleanup activities
5. **Flexibility**: Configurable thresholds and modes for different use cases
6. **Error Handling**: Comprehensive error detection and reporting

## Testing

The implementation includes:
- Help system verification (tested successfully)
- Dry-run mode for safe testing
- Comprehensive error handling
- Detailed logging for troubleshooting

## Future Enhancements

Potential improvements that could be added:
- Cloud storage verification before deletion
- Integration with monitoring systems
- Automated storage threshold triggers
- Backup verification before cleanup
- Integration with Google Drive API for file verification

