# Google Drive Upload for Rodent Mitochondrial Sequences

This document explains how to use the Google Drive upload functionality integrated into the `seqGet_aws.sh` pipeline.

## Overview

The Google Drive upload feature automatically uploads your processed mitochondrial FASTA sequences to a Google Drive folder, making it easy to share and access results from anywhere.

## Features

- **Automatic Upload**: Seamlessly integrated into the main processing pipeline
- **Timestamped Folders**: Creates organized folders with timestamps for each run
- **Progress Monitoring**: Real-time upload progress with file-by-file status
- **Upload Summary**: Generates detailed summary with processing metadata
- **Verification**: Confirms successful upload by listing remote files
- **Error Handling**: Retry logic and comprehensive error reporting
- **Flexible Configuration**: Can be enabled/disabled or automated

## Quick Start

### 1. Basic Usage (Integrated)

When running the main pipeline, you'll be prompted to upload results:

```bash
# Run the pipeline normally
./deployment/scripts/seqGet_aws.sh data/srr_list.txt

# At the end, you'll see:
# ==================================================
# GOOGLE DRIVE UPLOAD OPTION
# ==================================================
# Would you like to upload the generated FASTA files to Google Drive?
# Upload to Google Drive? (y/N)
```

Choose `y` to proceed with upload.

### 2. Standalone Upload

Upload results from a previous run:

```bash
# Upload from default location
./deployment/scripts/upload_to_gdrive.sh

# Upload from custom directory
./deployment/scripts/upload_to_gdrive.sh /path/to/results/mito_fasta
```

## Initial Setup

### First-Time Google Drive Configuration

The first time you use the upload feature, you'll need to configure Google Drive access:

1. **Automatic rclone Installation**: The script will install rclone if not present
2. **Google Drive Authentication**: Follow the interactive configuration:

```
1. Run: rclone config
2. Choose 'n' for new remote
3. Name: rodent_mt_gdrive
4. Choose 'drive' for Google Drive
5. Leave client_id and client_secret blank (press Enter)
6. Choose 'drive' scope (full access for upload)
7. Leave root_folder_id blank
8. Choose 'y' for advanced config
9. Choose 'y' to auto config (opens browser)
10. Authenticate in browser
11. Choose 'y' to confirm
12. Choose 'q' to quit
```

3. **Browser Authentication**: A browser window will open for Google account authentication
4. **One-Time Setup**: This configuration is saved and reused for future uploads

## Configuration Options

### Environment Variables

You can customize the upload behavior using environment variables:

```bash
# Disable Google Drive upload entirely
export ENABLE_GOOGLE_DRIVE=false
./deployment/scripts/seqGet_aws.sh data/srr_list.txt

# Enable automatic upload without prompting
export AUTO_UPLOAD_GDRIVE=true
./deployment/scripts/seqGet_aws.sh data/srr_list.txt

# Both options together
export ENABLE_GOOGLE_DRIVE=true
export AUTO_UPLOAD_GDRIVE=true
./deployment/scripts/seqGet_aws.sh data/srr_list.txt
```

### Script Configuration

Edit the configuration section in `seqGet_aws.sh`:

```bash
# Google Drive upload configuration
ENABLE_GOOGLE_DRIVE="${ENABLE_GOOGLE_DRIVE:-true}"    # Enable/disable feature
AUTO_UPLOAD_GDRIVE="${AUTO_UPLOAD_GDRIVE:-false}"     # Auto-upload without asking
```

## Upload Process

### What Gets Uploaded

1. **FASTA Files**: All `*_mito_sequences.fasta` files from successful processing
2. **Upload Summary**: Detailed metadata about the processing run
3. **Folder Organization**: Files are placed in timestamped folders

### Upload Structure

```
Google Drive/
└── rodent_mt_sequences_20241223_143052/
    ├── upload_summary_20241223_143052.txt
    ├── SRR123456_mito_sequences.fasta
    ├── SRR123457_mito_sequences.fasta
    └── SRR123458_mito_sequences.fasta
```

### Upload Summary Contents

The upload summary includes:
- Upload date and time
- Source directory path
- List of files with sizes and sequence counts
- Processing pipeline details
- AWS S3 source information

Example:
```
Rodent Mitochondrial Sequences Upload Summary
============================================
Upload Date: Mon Dec 23 14:30:52 UTC 2024
Batch Name: rodent_mt_sequences_20241223_143052
Source Directory: /pipeline/results/mito_fasta
Total Files: 3

File List:
  - SRR123456_mito_sequences.fasta (2.3K, 15 sequences)
  - SRR123457_mito_sequences.fasta (1.8K, 12 sequences)
  - SRR123458_mito_sequences.fasta (2.1K, 14 sequences)

Processing Details:
  - Pipeline: Adaptive Mitochondrial Sequence Extraction (Alignment-Free)
  - AWS S3 Source: https://registry.opendata.aws/ncbi-sra/
  - Processing Mode: sam-dump + fasterq-dump fallback
  - Output Format: FASTA sequences
```

## Progress Monitoring

During upload, you'll see real-time progress:

```
=== GOOGLE DRIVE UPLOAD ===
● Found 3 FASTA files to upload
● Testing Google Drive connection...
✓ Google Drive connection successful
● Creating batch directory: rodent_mt_sequences_20241223_143052
● Uploading summary file...
✓ Summary file uploaded successfully
● Uploading 3 FASTA files to Google Drive...
  Target: Google Drive/rodent_mt_sequences_20241223_143052/
  ● Uploading: SRR123456_mito_sequences.fasta (2.3K)
    ✓ Upload successful: SRR123456_mito_sequences.fasta
  ● Uploading: SRR123457_mito_sequences.fasta (1.8K)
    ✓ Upload successful: SRR123457_mito_sequences.fasta
  ● Uploading: SRR123458_mito_sequences.fasta (2.1K)
    ✓ Upload successful: SRR123458_mito_sequences.fasta

=== UPLOAD SUMMARY ===
✓ Successfully uploaded: 3 files
ℹ Total data uploaded: 6.2K
ℹ Google Drive folder: rodent_mt_sequences_20241223_143052

● Verifying uploads...
✓ Verification complete: 4 files found in Google Drive

Files in Google Drive (rodent_mt_sequences_20241223_143052):
  - upload_summary_20241223_143052.txt (892B)
  - SRR123456_mito_sequences.fasta (2.3K)
  - SRR123457_mito_sequences.fasta (1.8K)
  - SRR123458_mito_sequences.fasta (2.1K)

=== ACCESS INFORMATION ===
ℹ Your files have been uploaded to Google Drive
ℹ Folder name: rodent_mt_sequences_20241223_143052
ℹ To access: Look for the 'rodent_mt_sequences_20241223_143052' folder in your Google Drive
```

## Troubleshooting

### Common Issues

#### 1. rclone Not Found
```
⚠ rclone not found. Installing rclone...
```
**Solution**: The script will automatically install rclone. If installation fails, install manually:
```bash
curl https://rclone.org/install.sh | sudo bash
```

#### 2. Google Drive Authentication Failed
```
✗ Cannot connect to Google Drive. Please check your configuration.
```
**Solutions**:
- Re-run the configuration: `rclone config`
- Reconnect the remote: `rclone config reconnect rodent_mt_gdrive:`
- Check your internet connection

#### 3. Upload Fails
```
✗ Upload failed: SRR123456_mito_sequences.fasta
```
**Solutions**:
- Check available Google Drive storage space
- Verify internet connectivity
- The script automatically retries 3 times with 10 low-level retries

#### 4. No FASTA Files Found
```
⚠ No FASTA files found in /path/to/mito_fasta
```
**Solutions**:
- Verify the directory path
- Ensure the main pipeline completed successfully
- Check that files are named `*_mito_sequences.fasta`

### Manual Configuration

If automatic configuration fails, configure rclone manually:

```bash
# Start rclone configuration
rclone config

# Follow prompts to create new remote named "rodent_mt_gdrive"
# Choose "drive" for Google Drive
# Use default settings and authenticate via browser
```

### Testing Connection

Test your Google Drive connection:

```bash
# List remotes
rclone listremotes

# Test connection
rclone lsd rodent_mt_gdrive: --max-depth 1

# List existing uploads
rclone ls rodent_mt_gdrive: | grep "rodent_mt_sequences"
```

## Advanced Usage

### Custom Remote Name

To use a different remote name, modify the scripts:

```bash
# In seqGet_aws.sh and upload_to_gdrive.sh
GDRIVE_REMOTE="your_custom_remote_name"
```

### Batch Processing Multiple Directories

Upload multiple result directories:

```bash
# Upload multiple directories
for dir in /path/to/results_*/mito_fasta; do
    echo "Uploading $dir..."
    ./deployment/scripts/upload_to_gdrive.sh "$dir"
done
```

### Integration with Other Pipelines

The upload functions can be sourced and used in other scripts:

```bash
# Source the functions
source deployment/scripts/seqGet_aws.sh

# Call upload function directly
upload_to_google_drive "/path/to/fasta/files"
```

## Security Considerations

- **Authentication**: Uses OAuth2 for secure Google Drive access
- **Permissions**: Only requires drive scope (read/write access to your Google Drive)
- **Data Privacy**: Files are uploaded to your personal Google Drive account
- **Access Control**: You control sharing permissions in Google Drive

## Best Practices

1. **Regular Cleanup**: Periodically clean up old upload folders in Google Drive
2. **Backup Strategy**: Keep local copies as backup; Google Drive serves as convenient access
3. **Naming Convention**: Use descriptive folder names for easy identification
4. **Storage Monitoring**: Monitor Google Drive storage usage for large datasets
5. **Access Management**: Use Google Drive sharing features for collaboration

## Support

For issues with Google Drive upload functionality:

1. **Check Logs**: Review the success and error logs for detailed information
2. **Test rclone**: Verify rclone configuration works independently
3. **Network Issues**: Ensure stable internet connection for uploads
4. **Permission Issues**: Verify Google Drive has sufficient storage space

## Future Enhancements

Potential improvements for future versions:
- Integration with Google Drive API for direct folder targeting
- Compression options for large datasets
- Resume capability for interrupted uploads
- Integration with Google Colab for analysis
- Automatic sharing link generation
