#!/usr/bin/env bash
# Example configuration for Google Drive upload integration
# Copy this to gdrive_config.sh and modify as needed

# Google Drive configuration for seqGet_aws.sh
export ENABLE_GOOGLE_DRIVE=true
export AUTO_UPLOAD_GDRIVE=false  # Set to true for automatic upload without prompting

# Google Drive folder settings
# Replace with your actual Google Drive folder ID from the URL
export GDRIVE_PARENT_FOLDER="1ei-1UNkqdH_7kceDW2oSlf8r5lZKM6E5"
export GDRIVE_SHARED_DRIVE=true  # Set to true if uploading to a Shared Drive

# Script path (usually auto-detected, but can be overridden)
# export GDRIVE_SCRIPT_PATH="/path/to/upload_to_gdrive.sh"

echo "Google Drive configuration loaded:"
echo "  - Enable upload: $ENABLE_GOOGLE_DRIVE"
echo "  - Auto upload: $AUTO_UPLOAD_GDRIVE"
echo "  - Parent folder: $GDRIVE_PARENT_FOLDER"
echo "  - Shared Drive: $GDRIVE_SHARED_DRIVE"
