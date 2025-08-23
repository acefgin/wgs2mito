# Docker Container Integration for Google Drive Upload

This document describes the changes needed to integrate the new Google Drive upload functionality into the mito-pipeline-aws Docker container.

## Files to Include in Docker Container

### 1. Core Upload Script
- **File**: `deployment/scripts/upload_to_gdrive.sh`
- **Purpose**: Standalone Google Drive upload using OAuth device flow
- **Requirements**: Must be executable (`chmod +x`)

### 2. Updated Pipeline Script
- **File**: `deployment/scripts/seqGet_aws.sh`
- **Purpose**: Main pipeline script with integrated Google Drive upload
- **Changes**: Replaced rclone-based upload with OAuth-based upload_to_gdrive.sh

### 3. Configuration Example
- **File**: `deployment/scripts/gdrive_config_example.sh`
- **Purpose**: Example configuration for Google Drive settings
- **Usage**: Users can copy and modify for their needs

## Docker Build Requirements

### Additional Dependencies
Add to Dockerfile:
```dockerfile
# Install dependencies for Google Drive upload
RUN apt-get update && apt-get install -y \
    curl \
    jq \
    && rm -rf /var/lib/apt/lists/*
```

### File Permissions
Ensure scripts are executable:
```dockerfile
# Copy and set permissions for upload scripts
COPY deployment/scripts/upload_to_gdrive.sh /app/deployment/scripts/
COPY deployment/scripts/seqGet_aws.sh /app/deployment/scripts/
RUN chmod +x /app/deployment/scripts/*.sh
```

## Configuration Environment Variables

Users can configure Google Drive upload behavior using environment variables:

### Basic Configuration
```bash
# Enable/disable Google Drive upload
ENABLE_GOOGLE_DRIVE=true

# Auto-upload without prompting (for non-interactive use)
AUTO_UPLOAD_GDRIVE=false

# Google Drive folder ID (get from folder URL)
GDRIVE_PARENT_FOLDER="1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5"

# Set to true if uploading to a Shared Drive
GDRIVE_SHARED_DRIVE=true
```

### OAuth Configuration
```bash
# Path to OAuth client credentials (mount into container)
GDRIVE_CLIENT_SECRET="/app/config/client_secret.json"

# Path to token cache (mount persistent volume)
GDRIVE_TOKEN_FILE="/app/config/token.json"
```

## Docker Run Example

### With Google Drive Upload Enabled
```bash
docker run -it \
  -v /mnt/data:/mnt/data \
  -v /path/to/config:/app/config \
  -e ENABLE_GOOGLE_DRIVE=true \
  -e GDRIVE_PARENT_FOLDER="1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5" \
  -e GDRIVE_SHARED_DRIVE=true \
  mito-pipeline-aws:latest \
  /app/deployment/scripts/seqGet_aws.sh /data/srr_list.txt
```

### Required Mounted Files
1. **OAuth Credentials**: Mount `client_secret.json` into container
2. **Token Cache**: Mount persistent volume for token storage
3. **Data Directory**: Mount `/mnt/data` for results

## Usage Flow

1. **First Run**: OAuth device flow prompts user to authenticate
2. **Token Caching**: Authentication token saved for future runs
3. **Automatic Upload**: After processing, uploads all `*_mito_sequences.fasta` files
4. **Target Location**: Files uploaded to specified Google Drive folder

## Key Benefits

### Compared to Previous rclone Implementation:
- ✅ **No rclone dependency** - Uses only standard tools (curl, jq)
- ✅ **OAuth device flow** - More secure, no long-term credentials stored
- ✅ **Direct folder upload** - No timestamped subfolders, cleaner organization
- ✅ **Shared Drive support** - Works with both personal and shared drives
- ✅ **Better error handling** - Detailed error messages and debugging
- ✅ **Progress monitoring** - Real-time upload progress for large files

### Directory Structure:
```
/mnt/data/results/mito_fasta/
├── SRR13735269_mito_sequences.fasta
├── SRR13735268_mito_sequences.fasta
├── SRR13735267_mito_sequences.fasta
└── upload_summary_YYYYMMDD_HHMMSS.txt
```

All files are uploaded directly to the specified Google Drive folder without creating subfolders.
