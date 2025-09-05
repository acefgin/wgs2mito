# Google Drive Upload Initialization Guide for New AWS Instance

This guide walks you through setting up Google Drive upload functionality on a new AWS instance for the mitochondrial pipeline.

## 📋 Prerequisites

### 1. System Dependencies
First, ensure the required tools are installed:

```bash
# Update package manager
sudo apt update

# Install required dependencies
sudo apt install -y curl jq

# Verify installation
curl --version
jq --version
```

### 2. Pipeline Setup
Ensure the mitochondrial pipeline is properly set up:

```bash
# Clone/setup the pipeline (if not already done)
git clone <repository-url> ~/thylacine-wgs2mito_pipeline
cd ~/thylacine-wgs2mito_pipeline

# Make scripts executable
chmod +x scripts/run_background.sh
chmod +x deployment/scripts/upload_to_gdrive.sh
```

## 🔐 Google Cloud Console Setup

### Step 1: Create Google Cloud Project

1. **Go to [Google Cloud Console](https://console.cloud.google.com/)**
2. **Create a new project** or select an existing one
3. **Note down the project ID** for reference

### Step 2: Enable Google Drive API

1. **Navigate to APIs & Services > Library**
2. **Search for "Google Drive API"**
3. **Click on "Google Drive API"**
4. **Click "ENABLE"**

### Step 3: Create OAuth 2.0 Credentials

1. **Go to APIs & Services > Credentials**
2. **Click "CREATE CREDENTIALS" > "OAuth client ID"**
3. **If prompted, configure OAuth consent screen:**
   - Choose "External" (unless you have a Google Workspace)
   - Fill in required fields:
     - App name: "Rodent MT Pipeline"
     - User support email: your email
     - Developer contact information: your email
   - Add scopes: `https://www.googleapis.com/auth/drive.file`
   - Add test users: your email address

4. **Create OAuth client ID:**
   - Application type: **"Desktop application"**
   - Name: "Rodent MT Pipeline Client"
   - Click "CREATE"

5. **Download the credentials:**
   - Click the download button (⬇️) next to your new OAuth client
   - Save as `client_secret.json`

## 🚀 AWS Instance Setup

### Step 1: Upload Credentials to AWS Instance

```bash
# Option 1: Using SCP (from your local machine)
scp client_secret.json ec2-user@<your-instance-ip>:~/thylacine-wgs2mito_pipeline/

# Option 2: Using AWS Systems Manager Session Manager
# Upload via the AWS console or use AWS CLI

# Option 3: Create the file directly on the instance
# Copy the content of client_secret.json and paste it
nano ~/thylacine-wgs2mito_pipeline/client_secret.json
```

### Step 2: Verify File Placement

```bash
cd ~/thylacine-wgs2mito_pipeline

# Check if client_secret.json exists and has correct format
ls -la client_secret.json
jq '.installed.client_id' client_secret.json

# Should output your client ID (not "null")
```

### Step 3: Set Proper File Permissions

```bash
# Secure the credentials file
chmod 600 client_secret.json

# Verify permissions
ls -la client_secret.json
# Should show: -rw------- (read/write for owner only)
```

## 🔑 First-Time Authentication

### Step 1: Run Initial Authentication

```bash
cd ~/thylacine-wgs2mito_pipeline

# Test the Google Drive upload script
./deployment/scripts/upload_to_gdrive.sh --help

# Run authentication test (this will start OAuth flow)
./deployment/scripts/upload_to_gdrive.sh ./test_empty_dir 2>/dev/null || echo "Expected to fail - testing auth"
```

### Step 2: Complete OAuth Device Flow

When you run the script for the first time, you'll see:

```
=== OAuth Device Authorization ===
1) Visit: https://www.google.com/device
2) Enter code: ABC-DEF-GHI

Waiting for approval...
```

**On your local computer (with web browser):**

1. **Open** https://www.google.com/device
2. **Enter the device code** shown in the terminal (e.g., "ABC-DEF-GHI")
3. **Sign in** to your Google account
4. **Review permissions** - the app requests access to create and manage files
5. **Click "Allow"**

**Back on the AWS instance:**
- The script will automatically detect approval
- Authentication token will be saved to `token.json`
- You should see: "✓ Authentication successful"

### Step 3: Verify Authentication

```bash
# Check if token was created
ls -la token.json

# Test API connection
curl -s -H "Authorization: Bearer $(jq -r .token token.json)" \
  "https://www.googleapis.com/drive/v3/about?fields=user" | jq .user
```

You should see your Google account information.

## 🎯 Configure Target Folder

### Option 1: Use Existing Shared Drive Folder

The pipeline is pre-configured for folder ID: `1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5`

**Verify access:**
```bash
# Test access to the configured folder
curl -s -H "Authorization: Bearer $(jq -r .token token.json)" \
  "https://www.googleapis.com/drive/v3/files/1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5?supportsAllDrives=true" | jq .name
```

### Option 2: Create Your Own Folder

1. **Create a folder in Google Drive** via web interface
2. **Get the folder ID** from the URL:
   ```
   https://drive.google.com/drive/folders/1abc123def456ghi789
   ```
   Folder ID: `1abc123def456ghi789`

3. **Update configuration** (if needed):
   ```bash
   # Edit the gdrive_upload.sh script if you want to change the default
   nano scripts/gdrive_upload.sh
   # Look for: GDRIVE_PARENT_FOLDER="1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5"
   ```

## ✅ Test the Complete Setup

### Step 1: Create Test Files

```bash
cd ~/thylacine-wgs2mito_pipeline

# Create test directory and files
mkdir -p test_upload
echo ">test_sequence" > test_upload/test_mito_sequences.fasta
echo "ATCGATCGATCG" >> test_upload/test_mito_sequences.fasta
```

### Step 2: Test Upload

```bash
# Test upload to default shared drive folder
./deployment/scripts/upload_to_gdrive.sh test_upload --parent 1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5 --shared-drive

# You should see successful upload messages
```

### Step 3: Verify in Google Drive

1. **Open Google Drive** in your web browser
2. **Navigate to the target folder**
3. **Confirm** you see:
   - `test_mito_sequences.fasta`
   - `upload_summary_YYYYMMDD_HHMMSS.txt`

### Step 4: Clean Up Test

```bash
# Remove test files
rm -rf test_upload
```

## 🔧 Integration with Pipeline

### Automatic Upload Configuration

The `run_background.sh` script is already configured for automatic upload. Key settings:

```bash
# These are set automatically in the wrapper script:
export ENABLE_GOOGLE_DRIVE="true"
export AUTO_UPLOAD_GDRIVE="true"  # No user prompts
export GDRIVE_SCRIPT_PATH="./deployment/scripts/upload_to_gdrive.sh"
export GDRIVE_PARENT_FOLDER="1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5"
export GDRIVE_SHARED_DRIVE="true"
```

### Test Full Pipeline Integration

```bash
# Create a small test run
echo "SRR13735263" > test_srrs.txt

# Run background pipeline (this will auto-upload on completion)
./scripts/run_background.sh test_srrs.txt reference/mus_musculus_mt.fa ./test_results

# Monitor the log
tail -f mt_batch_*.log
```

## 🛠️ Troubleshooting

### Common Issues

#### 1. "Missing dependencies"
```bash
sudo apt update && sudo apt install -y curl jq
```

#### 2. "Client secret file not found"
```bash
# Verify file location and format
ls -la client_secret.json
jq . client_secret.json
```

#### 3. "Authentication failed"
```bash
# Remove old token and re-authenticate
rm token.json
./deployment/scripts/upload_to_gdrive.sh --help  # This will trigger re-auth
```

#### 4. "Cannot access parent folder"
```bash
# Test folder access
curl -s -H "Authorization: Bearer $(jq -r .token token.json)" \
  "https://www.googleapis.com/drive/v3/files/1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5?supportsAllDrives=true"
```

#### 5. "Upload script not executable"
```bash
chmod +x deployment/scripts/upload_to_gdrive.sh
chmod +x scripts/run_background.sh
```

### Debug Mode

Enable verbose debugging:

```bash
# Edit the upload script to enable verbose debugging
sed -i 's/VERBOSE_DEBUG=false/VERBOSE_DEBUG=true/' deployment/scripts/upload_to_gdrive.sh

# Run with debug output
./deployment/scripts/upload_to_gdrive.sh test_dir
```

## 📁 File Structure After Setup

```
~/thylacine-wgs2mito_pipeline/
├── client_secret.json          # OAuth credentials (secure)
├── token.json                  # Auth token (auto-generated)
├── scripts/
│   ├── run_background.sh       # Modified for auto-upload
│   └── gdrive_upload.sh        # Upload functions
└── deployment/
    └── scripts/
        └── upload_to_gdrive.sh # Main upload script
```

## 🔒 Security Best Practices

1. **Secure credentials:**
   ```bash
   chmod 600 client_secret.json token.json
   ```

2. **Don't commit credentials:**
   ```bash
   echo "client_secret.json" >> .gitignore
   echo "token.json" >> .gitignore
   ```

3. **Monitor access:**
   - Review Google Cloud Console > APIs & Services > Credentials regularly
   - Check Google Account > Security > Third-party apps with account access

4. **Rotate credentials periodically:**
   - Generate new OAuth client credentials every 6-12 months
   - Remove old credentials from Google Cloud Console

## ✅ Verification Checklist

- [ ] `curl` and `jq` installed
- [ ] Google Cloud project created
- [ ] Google Drive API enabled
- [ ] OAuth client credentials created and downloaded
- [ ] `client_secret.json` uploaded to AWS instance
- [ ] File permissions set correctly (600)
- [ ] OAuth device flow completed successfully
- [ ] `token.json` created and valid
- [ ] Test upload successful
- [ ] Files visible in Google Drive
- [ ] Pipeline integration working

## 🎉 You're Ready!

Your AWS instance is now configured for automatic Google Drive upload. When you run:

```bash
./scripts/run_background.sh srr_list.txt reference.fa output_dir
```

The pipeline will automatically upload `consensus/`, `logs/`, and `run_summary.tsv` to Google Drive upon successful completion!
