# Google Drive Upload Setup Guide

Setup guide for integrating Google Drive upload functionality with the mitochondrial pipeline.

## 📋 Prerequisites

### System Dependencies
```bash
# Install required tools
sudo apt update
sudo apt install -y curl jq

# Verify installation
curl --version && jq --version
```

### Pipeline Setup
```bash
# Ensure scripts are executable
chmod +x scripts/run_background.sh
chmod +x scripts/gdrive_upload.sh
```

## 🔐 Google Cloud Console Setup

### 1. Create Google Cloud Project
1. Go to [Google Cloud Console](https://console.cloud.google.com/)
2. Create a new project or select existing one
3. Note the project ID

### 2. Enable Google Drive API
1. Navigate to **APIs & Services > Library**
2. Search for "Google Drive API"
3. Click "ENABLE"

### 3. Create OAuth 2.0 Credentials
1. Go to **APIs & Services > Credentials**
2. Click **"CREATE CREDENTIALS" > "OAuth client ID"**
3. Configure OAuth consent screen (if prompted):
   - App name: "Rodent MT Pipeline"
   - User support email: your email
   - Add scopes: `https://www.googleapis.com/auth/drive.file`
   - Add test users: your email

4. Create OAuth client ID:
   - Application type: **"Desktop application"**
   - Name: "Rodent MT Pipeline Client"
   - Click "CREATE"

5. Download credentials as `client_secret.json`

## 🚀 Instance Configuration

### Upload Credentials
```bash
# Upload to your instance (choose one method)

# Option 1: SCP from local machine
scp client_secret.json user@instance-ip:~/rodent_mt_seq/

# Option 2: Create file directly on instance
nano ~/rodent_mt_seq/client_secret.json
# Paste the content of your downloaded file
```

### Set Permissions
```bash
cd ~/rodent_mt_seq

# Secure the credentials file
chmod 600 client_secret.json

# Verify file and permissions
ls -la client_secret.json
jq '.installed.client_id' client_secret.json
```

## 🔑 Authentication

### Initial Setup
```bash
cd ~/rodent_mt_seq

# Test authentication (triggers OAuth flow)
mkdir -p test_dir
echo "test" > test_dir/test.txt
./scripts/gdrive_upload.sh test_dir
```

### OAuth Device Flow
You'll see:
```
=== OAuth Device Authorization ===
1) Visit: https://www.google.com/device
2) Enter code: ABC-DEF-GHI

Waiting for approval...
```

**Complete on your local computer:**
1. Open https://www.google.com/device
2. Enter the device code (e.g., "ABC-DEF-GHI")
3. Sign in to your Google account
4. Click "Allow" to grant permissions

**Authentication completes automatically:**
- Token saved to `token.json`
- Shows: "✓ Authentication successful"

### Verify Setup
```bash
# Check token file
ls -la token.json

# Test API access
curl -s -H "Authorization: Bearer $(jq -r .access_token token.json)" \
  "https://www.googleapis.com/drive/v3/about?fields=user" | jq .user

# Clean up test
rm -rf test_dir
```

## 🎯 Pipeline Integration

### Automatic Upload (run_background.sh)
```bash
# Background processing with auto-upload
./scripts/run_background.sh srrs.txt reference/reference_mt.fasta /mnt/data/results/

# Automatically uploads after successful completion:
# - consensus/ folder
# - logs/ folder  
# - VCF files
# - run_summary.tsv
```

### Container Integration
```bash
# Container with Google Drive support
cd deployment/
docker run -d \
  -v /mnt/data:/mnt/data:rw \
  -v $(pwd)/data:/pipeline/data:ro \
  -v /mnt/data/mt_results:/pipeline/results:rw \
  -v ~/rodent_mt_seq/client_secret.json:/pipeline/client_secret.json:ro \
  -v ~/rodent_mt_seq/token.json:/pipeline/token.json:ro \
  -e ENABLE_GDRIVE=true \
  -e AUTO_UPLOAD=true \
  mito-pipeline \
  /pipeline/scripts/seqGet_aws.sh /pipeline/data/accessions.txt --background
```

### Manual Upload
```bash
# Upload specific results
./scripts/gdrive_upload.sh /mnt/data/results/

# Upload to custom folder
./scripts/gdrive_upload.sh /mnt/data/results/ --parent YOUR_FOLDER_ID --shared-drive
```

## 🔧 Configuration Options

### Environment Variables
```bash
# Enable Google Drive integration
export ENABLE_GDRIVE=true
export AUTO_UPLOAD=true

# Custom folder configuration (optional)
export GDRIVE_PARENT_FOLDER="your_folder_id"
export GDRIVE_SHARED_DRIVE=true
```

### Upload Behavior
- **Automatic**: Uploads after successful pipeline completion
- **Selective**: Only uploads essential files (consensus, logs, VCF, summary)
- **Organized**: Creates timestamped folders for each run
- **Efficient**: Excludes large BAM files to save bandwidth

## 🛠️ Troubleshooting

### Authentication Issues
```bash
# Re-authenticate
rm token.json
./scripts/gdrive_upload.sh test_dir

# Check credentials format
jq . client_secret.json
```

### Upload Issues
```bash
# Test folder access
curl -s -H "Authorization: Bearer $(jq -r .access_token token.json)" \
  "https://www.googleapis.com/drive/v3/files/FOLDER_ID?supportsAllDrives=true"

# Debug upload
DEBUG=1 ./scripts/gdrive_upload.sh /path/to/results/
```

### Permission Issues
```bash
# Fix file permissions
chmod 600 client_secret.json token.json

# Check script permissions
chmod +x scripts/gdrive_upload.sh
```

## 📁 File Structure After Setup

```
~/rodent_mt_seq/
├── client_secret.json          # OAuth credentials (600 permissions)
├── token.json                  # Auth token (auto-generated, 600 permissions)
├── scripts/
│   ├── run_background.sh       # Auto-upload integration
│   └── gdrive_upload.sh        # Upload functionality
└── deployment/
    └── scripts/
        └── upload_to_gdrive.sh # Container upload script
```

## 🔒 Security

### File Permissions
```bash
# Secure credentials
chmod 600 client_secret.json token.json

# Verify
ls -la client_secret.json token.json
```

### Git Ignore
```bash
# Don't commit credentials
echo "client_secret.json" >> .gitignore
echo "token.json" >> .gitignore
```

### Access Monitoring
- Review Google Cloud Console credentials regularly
- Monitor third-party app access in Google Account settings
- Rotate credentials every 6-12 months

## ✅ Quick Verification

```bash
# 1. Check dependencies
curl --version && jq --version

# 2. Verify credentials
jq '.installed.client_id' client_secret.json

# 3. Test authentication
./scripts/gdrive_upload.sh --help

# 4. Test upload
mkdir test_upload
echo "test" > test_upload/test.txt
./scripts/gdrive_upload.sh test_upload
rm -rf test_upload

# 5. Verify in Google Drive web interface
```

## 🎉 Ready to Use

Your setup is complete! The pipeline will automatically upload results:

### Container Usage
```bash
cd deployment/
source docker/mito-aliases.sh
mito-run-mus                    # Results auto-uploaded
```

### Direct Script Usage  
```bash
cd scripts/
./run_background.sh srrs.txt ../reference/reference_mt.fasta /mnt/data/results/
# Results automatically uploaded upon completion
```

The pipeline uploads essential outputs (consensus sequences, logs, VCF files, depth analysis) while preserving storage space by excluding large intermediate files.