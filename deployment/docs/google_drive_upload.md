# Google Drive Upload for Rodent Mitochondrial Sequences

This document explains how to use the Google Drive upload functionality for uploading mitochondrial FASTA sequences directly to Google Drive using OAuth device flow authentication.

## Overview

The Google Drive upload feature uploads your processed mitochondrial FASTA sequences directly to a specified Google Drive folder using the Google Drive API v3. It supports both regular Google Drive folders and Shared Drive folders.

## Features

- **OAuth Device Flow**: Secure authentication using Google's OAuth 2.0 device flow
- **Direct API Integration**: Uses Google Drive API v3 directly (no rclone dependency)
- **Shared Drive Support**: Works with both personal Google Drive and Shared Drives
- **Flexible Targeting**: Upload to specific folders or root directory
- **Progress Monitoring**: Real-time upload progress with file-by-file status
- **Upload Summary**: Generates detailed summary with processing metadata
- **Verification**: Confirms successful upload by querying the API
- **Error Handling**: Comprehensive error reporting and debugging
- **Resumable Uploads**: Uses resumable upload protocol for reliability

## Quick Start

### Prerequisites

1. **Dependencies**: Install required tools:
   ```bash
   sudo apt-get install curl jq
   ```

2. **OAuth Client**: Ensure you have a `client_secret.json` file with Google OAuth credentials

### Basic Usage

```bash
# Upload to Shared Drive folder
./deployment/scripts/upload_to_gdrive.sh /path/to/results/mito_fasta --parent FOLDER_ID --shared-drive
```

### Command Line Options

```bash
./deployment/scripts/upload_to_gdrive.sh [FASTA_DIRECTORY] [OPTIONS]

Arguments:
  FASTA_DIRECTORY         Directory containing *_mito_sequences.fasta files
                         Default: ./mito_fasta

Options:
  --client-secret PATH    Path to client_secret.json file (default: ./client_secret.json)
  --parent FOLDER_ID     Google Drive folder ID to upload into (optional)
  --shared-drive         Use if parent folder is in a Shared Drive
  --token PATH           Path to cached token file (default: ./token.json)
  -h, --help             Show help message
```

## Initial Setup

### OAuth Client Configuration

1. **Create OAuth Client**: 
   - Go to [Google Cloud Console](https://console.cloud.google.com/)
   - Create or select a project
   - Enable Google Drive API
   - Create OAuth 2.0 credentials (Desktop application)
   - Download the `client_secret.json` file

2. **Place Client Secret**: Put the `client_secret.json` file in your project directory

### First-Time Authentication

The first time you run the script, it will automatically start the OAuth device flow:

```
=== OAuth Device Authorization ===
1) Visit: https://www.google.com/device
2) Enter code: ABC-DEF-GHI

Waiting for approval...
```

1. **Visit the URL**: Open the provided verification URL in your browser
2. **Enter Code**: Type the displayed device code
3. **Authorize**: Sign in to your Google account and grant permissions
4. **Automatic Save**: The script will automatically save your authentication token

The token is saved to `token.json` and will be reused for future uploads. If the token expires, it will be automatically refreshed.

## Configuration Options

### File Locations

Default file locations can be customized:

```bash
# Custom client secret location
./deployment/scripts/upload_to_gdrive.sh --client-secret /path/to/client_secret.json

# Custom token cache location  
./deployment/scripts/upload_to_gdrive.sh --token /path/to/token.json
```

### Finding Google Drive Folder IDs

To upload to a specific folder, you need its Google Drive folder ID:

1. **From URL**: Open the folder in Google Drive, the ID is in the URL:
   ```
   https://drive.google.com/drive/folders/1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5
   ```
   The folder ID is: `1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5`

2. **Shared Drives**: For folders in Shared Drives, add the `--shared-drive` flag:
   ```bash
   ./deployment/scripts/upload_to_gdrive.sh --parent 1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5 --shared-drive
   ```

## Upload Process

### What Gets Uploaded

1. **FASTA Files**: All `*_mito_sequences.fasta` files from the specified directory
2. **Upload Summary**: Detailed metadata about the upload

### Upload Structure

Files are uploaded directly to the specified folder (or Google Drive root if no parent specified):

```
Google Drive/WMGP_mitogenomes/        # Your specified folder
├── upload_summary_20241223_143052.txt
├── SRR123456_mito_sequences.fasta
├── SRR123457_mito_sequences.fasta
└── SRR123458_mito_sequences.fasta
```

**Note**: The script uploads directly to your target folder without creating subfolders.

### Upload Summary Contents

The upload summary includes:
- Upload date and time
- Source directory path
- Target folder ID
- List of files with sizes and sequence counts

Example:
```
Rodent Mitochondrial Sequences Upload
====================================
Upload Date: Mon Dec 23 14:30:52 UTC 2024
Source Directory: /mnt/data/results/mito_fasta
Total Files: 7
Target Folder ID: 1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5

File List:
  - SRR13735269_mito_sequences.fasta (62.6M, 1543 sequences)
  - SRR13735268_mito_sequences.fasta (59.8M, 1489 sequences)
  - SRR13735267_mito_sequences.fasta (120.6M, 2987 sequences)
  - SRR13735266_mito_sequences.fasta (125M, 3102 sequences)
  - SRR13735265_mito_sequences.fasta (107.8M, 2675 sequences)
  - SRR13735264_mito_sequences.fasta (97.6M, 2421 sequences)
  - SRR13735263_mito_sequences.fasta (532M, 13189 sequences)
```

## Progress Monitoring

During upload, you'll see real-time progress:

```
============================================================
GOOGLE DRIVE UPLOAD FOR RODENT MT SEQUENCES
============================================================
ℹ Source directory: /mnt/data/results/mito_fasta
ℹ Client secret: ./client_secret.json
ℹ Token file: ./token.json
ℹ Parent folder: 1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5
ℹ Using Shared Drive support
ℹ Target: Google Drive folder (timestamped)

--------------------------------------------------
SETUP
--------------------------------------------------
✓ All dependencies available (curl, jq)
✓ Loaded OAuth client configuration
✓ Using cached token

--------------------------------------------------
UPLOAD
--------------------------------------------------
ℹ Found 7 FASTA files to upload
● Testing Google Drive connection...
✓ Connected as: Your Name
● Verifying parent folder access...
✓ Parent folder verified: WMGP_mitogenomes
ℹ Uploading directly to specified parent folder
● Uploading summary...
✓ Summary uploaded
● Uploading FASTA files...
ℹ Processing 7 files...
  ● SRR13735269_mito_sequences.fasta (62.6M)
    ✓ Success
  ● SRR13735268_mito_sequences.fasta (59.8M)
    ✓ Success
  ● SRR13735267_mito_sequences.fasta (120.6M)
    ✓ Success

=== UPLOAD COMPLETE ===
✓ Successful: 7 files
ℹ Target folder ID: 1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5

● Verifying upload...
✓ Found 8 files in target folder
```

## Troubleshooting

### Common Issues

#### 1. Missing Dependencies
```
✗ Missing required dependencies: jq
ℹ Please install: sudo apt-get install jq
```
**Solution**: Install the missing dependencies:
```bash
sudo apt-get install curl jq
```

#### 2. Authentication Issues
```
✗ Cannot access parent folder: File not found
```
**Solutions**:
- Verify the folder ID is correct
- Check if you have access to this folder
- For Shared Drive folders, add `--shared-drive` flag
- Try without `--parent` to upload to your root Drive folder

#### 3. OAuth Authentication Failed
```
✗ Authorization failed: invalid_grant
```
**Solutions**:
- Delete the token file: `rm token.json`
- Re-run the script to start fresh authentication
- Ensure your system clock is accurate

#### 4. Upload Fails
```
✗ Upload failed for: SRR123456_mito_sequences.fasta
Debug: Response: {"error": {"code": 403, "message": "Insufficient Permission"}}
```
**Solutions**:
- Check available Google Drive storage space
- Verify you have write permissions to the target folder
- For Shared Drives, ensure you have the correct permissions

#### 5. No FASTA Files Found
```
✗ No FASTA files (*_mito_sequences.fasta) found in /path/to/mito_fasta
```
**Solutions**:
- Verify the directory path exists
- Check that files are named `*_mito_sequences.fasta`
- Ensure the directory contains the expected files

### Manual Token Reset

If authentication issues persist, manually reset the token:

```bash
# Remove existing token
rm token.json

# Re-run script for fresh authentication
./deployment/scripts/upload_to_gdrive.sh

# The script will automatically start OAuth device flow
```

### Testing Connection

Test your Google Drive connection and permissions:

```bash
# Test basic connection (requires token.json)
curl -s -H "Authorization: Bearer $(jq -r .token token.json)" \
  "https://www.googleapis.com/drive/v3/about?fields=user"

# Test folder access (replace FOLDER_ID)
curl -s -H "Authorization: Bearer $(jq -r .token token.json)" \
  "https://www.googleapis.com/drive/v3/files/FOLDER_ID?supportsAllDrives=true"
```

## Advanced Usage

### Batch Processing Multiple Directories

Upload multiple result directories:

```bash
# Upload multiple directories to the same parent folder
for dir in /path/to/results_*/mito_fasta; do
    echo "Uploading $dir..."
    ./deployment/scripts/upload_to_gdrive.sh "$dir" --parent FOLDER_ID --shared-drive
done
```

### Custom Authentication Files

Use different OAuth configurations:

```bash
# Different client secret for different projects
./deployment/scripts/upload_to_gdrive.sh \
  --client-secret /path/to/project1_client_secret.json \
  --token /path/to/project1_token.json

# Different configuration for different users
./deployment/scripts/upload_to_gdrive.sh \
  --client-secret /path/to/client_secret.json \
  --token /home/user2/.gdrive_token.json
```

### Automation Examples

```bash
#!/bin/bash
# Automated upload script

PARENT_FOLDER="1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5"
RESULTS_DIR="/mnt/data/results/mito_fasta"

# Check if results exist
if [ -d "$RESULTS_DIR" ]; then
    echo "Starting automated upload..."
    ./deployment/scripts/upload_to_gdrive.sh \
        "$RESULTS_DIR" \
        --parent "$PARENT_FOLDER" \
        --shared-drive
    echo "Upload completed"
else
    echo "Results directory not found: $RESULTS_DIR"
    exit 1
fi
```

## Security Considerations

- **OAuth 2.0 Device Flow**: Uses secure OAuth 2.0 device flow for authentication
- **Limited Scope**: Only requests `drive.file` scope (access to files created by the app)
- **Token Security**: Tokens are stored locally and automatically refreshed
- **No Password Storage**: No passwords or long-term credentials stored
- **HTTPS Only**: All API communications use HTTPS encryption

## Best Practices

1. **Token Management**: Keep `token.json` secure and don't share it
2. **Folder Organization**: Use descriptive folder names for easy identification
3. **Storage Monitoring**: Monitor Google Drive storage usage for large datasets
4. **Access Control**: Use Google Drive sharing features for collaboration
5. **Regular Cleanup**: Periodically clean up old uploaded files

## Performance Tips

1. **Network Connection**: Ensure stable, high-speed internet for large file uploads
2. **File Size**: Large files use resumable uploads automatically
3. **Rate Limiting**: Script includes delays to avoid API rate limits
4. **Parallel Uploads**: Files are uploaded sequentially to avoid overwhelming the API

## Integration Examples

### With CI/CD Pipelines

```bash
# In your CI/CD script
if [ "$UPLOAD_TO_GDRIVE" = "true" ]; then
    ./deployment/scripts/upload_to_gdrive.sh \
        "${RESULTS_DIR}" \
        --parent "${GDRIVE_FOLDER_ID}" \
        --shared-drive \
        --client-secret "${CLIENT_SECRET_PATH}" \
        --token "${TOKEN_PATH}"
fi
```

### With Workflow Automation

```bash
# In a workflow script
./run_analysis.sh
if [ $? -eq 0 ]; then
    echo "Analysis complete, uploading results..."
    ./deployment/scripts/upload_to_gdrive.sh ./results/mito_fasta
fi
```
