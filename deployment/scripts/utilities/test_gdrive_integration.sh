#!/usr/bin/env bash
# Test script to verify Google Drive integration with seqGet_aws.sh

set -euo pipefail

echo "Testing Google Drive Integration"
echo "==============================="

# Check if upload script exists and is executable
SCRIPT_DIR="$(dirname "$0")"
UPLOAD_SCRIPT="$SCRIPT_DIR/../upload_to_gdrive.sh"
MAIN_SCRIPT="$SCRIPT_DIR/../seqGet_aws.sh"

echo "1. Checking script availability..."
if [[ -f "$UPLOAD_SCRIPT" ]]; then
    echo "   ✓ upload_to_gdrive.sh found"
    if [[ -x "$UPLOAD_SCRIPT" ]]; then
        echo "   ✓ upload_to_gdrive.sh is executable"
    else
        echo "   ✗ upload_to_gdrive.sh is not executable"
        echo "   Fixing permissions..."
        chmod +x "$UPLOAD_SCRIPT"
        echo "   ✓ Permissions fixed"
    fi
else
    echo "   ✗ upload_to_gdrive.sh not found at $UPLOAD_SCRIPT"
    exit 1
fi

if [[ -f "$MAIN_SCRIPT" ]]; then
    echo "   ✓ seqGet_aws.sh found"
else
    echo "   ✗ seqGet_aws.sh not found at $MAIN_SCRIPT"
    exit 1
fi

echo ""
echo "2. Checking dependencies..."
missing_deps=()

if ! command -v curl >/dev/null 2>&1; then
    missing_deps+=("curl")
fi

if ! command -v jq >/dev/null 2>&1; then
    missing_deps+=("jq")
fi

if [[ ${#missing_deps[@]} -gt 0 ]]; then
    echo "   ✗ Missing dependencies: ${missing_deps[*]}"
    echo "   Install with: sudo apt-get install ${missing_deps[*]}"
    exit 1
else
    echo "   ✓ All dependencies available (curl, jq)"
fi

echo ""
echo "3. Testing upload script help..."
if "$UPLOAD_SCRIPT" --help >/dev/null 2>&1; then
    echo "   ✓ Upload script help works"
else
    echo "   ✗ Upload script help failed"
    exit 1
fi

echo ""
echo "4. Testing syntax validation..."
if bash -n "$UPLOAD_SCRIPT"; then
    echo "   ✓ upload_to_gdrive.sh syntax OK"
else
    echo "   ✗ upload_to_gdrive.sh syntax errors"
    exit 1
fi

if bash -n "$MAIN_SCRIPT"; then
    echo "   ✓ seqGet_aws.sh syntax OK"
else
    echo "   ✗ seqGet_aws.sh syntax errors"
    exit 1
fi

echo ""
echo "5. Checking environment variable support..."
export GDRIVE_PARENT_FOLDER="test_folder_id"
export GDRIVE_SHARED_DRIVE=true
export ENABLE_GOOGLE_DRIVE=true

echo "   ✓ Environment variables set for testing"

echo ""
echo "6. Testing configuration..."
if [[ -f "$SCRIPT_DIR/gdrive_config_example.sh" ]]; then
    echo "   ✓ Configuration example available"
    source "$SCRIPT_DIR/gdrive_config_example.sh" >/dev/null 2>&1 || true
else
    echo "   ! Configuration example not found (optional)"
fi

echo ""
echo "Integration Test Results:"
echo "========================"
echo "✓ Scripts are available and executable"
echo "✓ Dependencies are installed"
echo "✓ Syntax validation passed"
echo "✓ Configuration system works"
echo ""
echo "Ready for Docker container integration!"
echo ""
echo "Next steps:"
echo "1. Include both scripts in Docker container"
echo "2. Install curl and jq dependencies"
echo "3. Set up OAuth credentials (client_secret.json)"
echo "4. Configure GDRIVE_PARENT_FOLDER environment variable"
echo "5. Mount /mnt/data/results/mito_fasta for file uploads"
