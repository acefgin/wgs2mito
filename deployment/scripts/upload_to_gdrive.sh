#!/usr/bin/env bash
# Standalone Google Drive Upload Script for Rodent Mitochondrial Sequences
# 
# This script uploads FASTA files from a previous seqGet_aws.sh run to Google Drive
# using OAuth device flow and Google Drive API v3
# 
# Usage: ./upload_to_gdrive.sh [FASTA_DIRECTORY] [OPTIONS]
#   FASTA_DIRECTORY: Directory containing *_mito_sequences.fasta files (default: ./mito_fasta)
#   --client-secret: Path to client_secret.json (default: ./client_secret.json)
#   --parent: Google Drive folder ID to upload into (optional)
#   --shared-drive: Use if parent folder is in a Shared Drive
#   --token: Path to cached token file (default: ./token.json)

set -euo pipefail

# Debug: Add trap to catch any exits and errors
trap 'echo "DEBUG: Script exiting with status $? from line $LINENO in function ${FUNCNAME[0]:-main}" >&2; echo "DEBUG: Call stack: ${FUNCNAME[*]}" >&2' EXIT
trap 'echo "DEBUG: Error at line $LINENO in function ${FUNCNAME[0]:-main}: last command returned $?" >&2' ERR

# Configuration
DEFAULT_FASTA_DIR="./mito_fasta"
DEFAULT_CLIENT_SECRET="./client_secret.json"
DEFAULT_TOKEN_FILE="./token.json"
PARENT_FOLDER=""
SHARED_DRIVE=false

# Google API endpoints
DEVICE_AUTH_URL="https://oauth2.googleapis.com/device/code"
TOKEN_URL="https://oauth2.googleapis.com/token"
DRIVE_API_BASE="https://www.googleapis.com/drive/v3"
UPLOAD_API_BASE="https://www.googleapis.com/upload/drive/v3"
SCOPES="https://www.googleapis.com/auth/drive"

# Colors and symbols (simplified)
if [[ -t 1 ]] && command -v tput >/dev/null 2>&1; then
    RED='\033[0;31m'
    GREEN='\033[0;32m'
    YELLOW='\033[1;33m'
    BLUE='\033[0;34m'
    CYAN='\033[0;36m'
    GRAY='\033[0;90m'
    NC='\033[0m'
    BOLD='\033[1m'
    SUCCESS_SYMBOL='✓'
    ERROR_SYMBOL='✗'
    WARNING_SYMBOL='⚠'
    INFO_SYMBOL='ℹ'
    PROCESSING_SYMBOL='●'
else
    RED='' GREEN='' YELLOW='' BLUE='' CYAN='' GRAY='' NC='' BOLD=''
    SUCCESS_SYMBOL='[OK]' ERROR_SYMBOL='[ERR]' WARNING_SYMBOL='[WARN]' INFO_SYMBOL='[INFO]' PROCESSING_SYMBOL='[PROC]'
fi

print_header() {
    local title="$1"
    local width=60
    local border=$(printf "%-${width}s" "" | tr ' ' '=')
    
    echo -e "\n${CYAN}$border${NC}"
    echo -e "${CYAN}$title${NC}"
    echo -e "${CYAN}$border${NC}"
}

print_section() {
    local title="$1"
    local width=50
    local border=$(printf "%-${width}s" "" | tr ' ' '-')
    
    echo -e "\n${CYAN}$border${NC}"
    echo -e "${CYAN}$title${NC}"
    echo -e "${CYAN}$border${NC}"
}

check_dependencies() {
    local missing_deps=()
    
    if ! command -v curl >/dev/null 2>&1; then
        missing_deps+=("curl")
    fi
    
    if ! command -v jq >/dev/null 2>&1; then
        missing_deps+=("jq")
    fi
    
    if [[ ${#missing_deps[@]} -gt 0 ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} Missing required dependencies: ${missing_deps[*]}"
        echo -e "${YELLOW}${INFO_SYMBOL}${NC} Please install: sudo apt-get install ${missing_deps[*]}"
        exit 1
    fi
    
    echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} All dependencies available (curl, jq)"
}

load_client_info() {
    local client_secret_file="$1"
    
    if [[ ! -f "$client_secret_file" ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} Client secret file not found: $client_secret_file"
        exit 1
    fi
    
    if ! jq -e '.installed' "$client_secret_file" >/dev/null 2>&1; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} Invalid client secret format. Expected 'installed' OAuth client."
        exit 1
    fi
    
    CLIENT_ID=$(jq -r '.installed.client_id' "$client_secret_file")
    CLIENT_SECRET=$(jq -r '.installed.client_secret // ""' "$client_secret_file")
    
    if [[ -z "$CLIENT_ID" ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} No client_id found in $client_secret_file"
        exit 1
    fi
    
    echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Loaded OAuth client configuration"
}

device_authorize() {
    echo -e "${PROCESSING_SYMBOL} Starting OAuth device flow..."
    
    local response=$(curl -s -X POST "$DEVICE_AUTH_URL" \
        -H "Content-Type: application/x-www-form-urlencoded" \
        -d "client_id=$CLIENT_ID" \
        -d "scope=$SCOPES")
    
    if [[ -z "$response" ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} Failed to start device authorization"
        exit 1
    fi
    
    DEVICE_CODE=$(echo "$response" | jq -r '.device_code')
    USER_CODE=$(echo "$response" | jq -r '.user_code')
    VERIFICATION_URL=$(echo "$response" | jq -r '.verification_url')
    POLL_INTERVAL=$(echo "$response" | jq -r '.interval // 5')
    
    if [[ "$DEVICE_CODE" == "null" || "$USER_CODE" == "null" ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} Device authorization failed:"
        echo "$response" | jq -r '.error_description // .error // .'
        exit 1
    fi
    
    echo ""
    echo -e "${CYAN}=== OAuth Device Authorization ===${NC}"
    echo -e "${YELLOW}${INFO_SYMBOL}${NC} 1) Visit: ${BOLD}$VERIFICATION_URL${NC}"
    echo -e "${YELLOW}${INFO_SYMBOL}${NC} 2) Enter code: ${BOLD}$USER_CODE${NC}"
    echo ""
    echo -e "${PROCESSING_SYMBOL} Waiting for approval..."
}

device_poll_token() {
    while true; do
        local response=$(curl -s -X POST "$TOKEN_URL" \
            -H "Content-Type: application/x-www-form-urlencoded" \
            -d "client_id=$CLIENT_ID" \
            -d "client_secret=$CLIENT_SECRET" \
            -d "device_code=$DEVICE_CODE" \
            -d "grant_type=urn:ietf:params:oauth:grant-type:device_code")
        
        local error=$(echo "$response" | jq -r '.error // empty')
        
        if [[ -z "$error" ]]; then
            # Success
            ACCESS_TOKEN=$(echo "$response" | jq -r '.access_token')
            REFRESH_TOKEN=$(echo "$response" | jq -r '.refresh_token // empty')
            
            if [[ -n "$ACCESS_TOKEN" && "$ACCESS_TOKEN" != "null" ]]; then
                echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Authorization successful!"
                return 0
            fi
        elif [[ "$error" == "authorization_pending" ]]; then
            sleep "$POLL_INTERVAL"
            continue
        elif [[ "$error" == "slow_down" ]]; then
            POLL_INTERVAL=$((POLL_INTERVAL + 5))
            sleep "$POLL_INTERVAL"
            continue
        else
            echo -e "${RED}${ERROR_SYMBOL}${NC} Authorization failed:"
            echo "$response" | jq -r '.error_description // .error'
            exit 1
        fi
    done
}

save_token() {
    local token_file="$1"
    
    cat > "$token_file" <<EOF
{
  "token": "$ACCESS_TOKEN",
  "refresh_token": "$REFRESH_TOKEN",
  "token_uri": "$TOKEN_URL",
  "client_id": "$CLIENT_ID",
  "client_secret": "$CLIENT_SECRET",
  "scopes": ["$SCOPES"]
}
EOF
    echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Token saved to: $token_file"
}

load_and_refresh_token() {
    local token_file="$1"
    
    if [[ ! -f "$token_file" ]]; then
        return 1
    fi
    
    ACCESS_TOKEN=$(jq -r '.token' "$token_file")
    REFRESH_TOKEN=$(jq -r '.refresh_token // empty' "$token_file")
    
    # Test if token is still valid
    local test_response=$(curl -s -H "Authorization: Bearer $ACCESS_TOKEN" \
        "$DRIVE_API_BASE/about?fields=user" 2>/dev/null)
    
    if echo "$test_response" | jq -e '.user' >/dev/null 2>&1; then
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Using cached token"
        return 0
    fi
    
    # Try to refresh token
    if [[ -n "$REFRESH_TOKEN" && "$REFRESH_TOKEN" != "null" ]]; then
        echo -e "${PROCESSING_SYMBOL} Refreshing token..."
        
        local client_id=$(jq -r '.client_id' "$token_file")
        local client_secret=$(jq -r '.client_secret' "$token_file")
        
        local refresh_response=$(curl -s -X POST "$TOKEN_URL" \
            -H "Content-Type: application/x-www-form-urlencoded" \
            -d "client_id=$client_id" \
            -d "client_secret=$client_secret" \
            -d "refresh_token=$REFRESH_TOKEN" \
            -d "grant_type=refresh_token")
        
        local new_token=$(echo "$refresh_response" | jq -r '.access_token // empty')
        if [[ -n "$new_token" && "$new_token" != "null" ]]; then
            ACCESS_TOKEN="$new_token"
            # Update token file
            jq ".token = \"$ACCESS_TOKEN\"" "$token_file" > "$token_file.tmp" && mv "$token_file.tmp" "$token_file"
            echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Token refreshed successfully"
            return 0
        fi
    fi
    
    echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Token expired and refresh failed"
    return 1
}

validate_token_scope() {
    local token_file="$1"
    
    # Check if this is a shared drive operation
    if [[ "$SHARED_DRIVE" == "true" && -f "$token_file" ]]; then
        # Check if token has the old limited scope by trying to access a shared drive feature
        local test_response=$(curl -s -H "Authorization: Bearer $ACCESS_TOKEN" \
            "$DRIVE_API_BASE/drives?pageSize=1" 2>/dev/null)
        
        if echo "$test_response" | jq -e '.error' >/dev/null 2>&1; then
            local error_reason=$(echo "$test_response" | jq -r '.error.errors[0].reason // empty')
            if [[ "$error_reason" == "insufficientPermissions" ]]; then
                echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Current token has insufficient permissions for shared drive access"
                echo "Token was created with limited scope. Deleting token file to re-authenticate with full permissions..."
                rm -f "$token_file"
                return 1
            fi
        fi
    fi
    return 0
}

setup_authentication() {
    local client_secret_file="$1"
    local token_file="$2"
    
    # Load client configuration
    load_client_info "$client_secret_file"
    
    # Try to use existing token
    if load_and_refresh_token "$token_file"; then
        # Validate token scope for shared drive operations
        if validate_token_scope "$token_file"; then
            return 0
        fi
        # If validation failed, token was deleted, continue to re-authentication
    fi
    
    # Need fresh authentication
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Authentication required"
    device_authorize
    device_poll_token
    save_token "$token_file"
}

create_drive_folder() {
    local folder_name="$1"
    local parent_id="$2"
    
    local metadata="{\"name\": \"$folder_name\", \"mimeType\": \"application/vnd.google-apps.folder\""
    if [[ -n "$parent_id" ]]; then
        metadata="$metadata, \"parents\": [\"$parent_id\"]"
    fi
    metadata="$metadata}"
    
    local supports_param=""
    if [[ "$SHARED_DRIVE" == "true" ]]; then
        supports_param="supportsAllDrives=true&includeItemsFromAllDrives=true"
    fi
    
    local response=$(curl -s -X POST "$DRIVE_API_BASE/files?$supports_param" \
        -H "Authorization: Bearer $ACCESS_TOKEN" \
        -H "Content-Type: application/json" \
        -d "$metadata")
    
    local folder_id=$(echo "$response" | jq -r '.id // empty')
    if [[ -n "$folder_id" && "$folder_id" != "null" ]]; then
        echo "$folder_id"
        return 0
    else
        echo -e "${RED}${ERROR_SYMBOL}${NC} Failed to create folder: $folder_name" >&2
        echo "$response" | jq -r '.error.message // .error // .' >&2
        return 1
    fi
}

upload_file_to_drive() {
    local file_path="$1"
    local parent_id="$2"
    local filename=$(basename "$file_path")
    
    echo -e "    ${GRAY}Debug: upload_file_to_drive called for $filename${NC}" >&2
    
    if [[ ! -f "$file_path" ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} File not found: $file_path" >&2
        return 1
    fi
    
    # Prepare metadata
    local metadata="{\"name\": \"$filename\""
    if [[ -n "$parent_id" ]]; then
        metadata="$metadata, \"parents\": [\"$parent_id\"]"
    fi
    metadata="$metadata}"
    
    local supports_param=""
    if [[ "$SHARED_DRIVE" == "true" ]]; then
        supports_param="&supportsAllDrives=true&includeItemsFromAllDrives=true"
    fi
    
    # Use resumable upload for better reliability
    # First, initiate the resumable upload and get headers
    local temp_headers="/tmp/upload_headers_$$"
    local init_response=$(curl -s -X POST "$UPLOAD_API_BASE/files?uploadType=resumable$supports_param" \
        -H "Authorization: Bearer $ACCESS_TOKEN" \
        -H "Content-Type: application/json" \
        -d "$metadata" \
        -D "$temp_headers" \
        -w "%{http_code}")
    
    # Extract upload URL from headers
    local upload_url=""
    if [[ -f "$temp_headers" ]]; then
        upload_url=$(grep -i "^location:" "$temp_headers" | sed 's/\r$//' | cut -d' ' -f2- | tr -d '\r\n')
        rm -f "$temp_headers"
    fi
    
    if [[ -z "$upload_url" || "$init_response" != "200" ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} Failed to initiate upload for: $filename (HTTP: $init_response)" >&2
        echo "Debug: API endpoint: $UPLOAD_API_BASE/files?uploadType=resumable$supports_param" >&2
        echo "Debug: Metadata: $metadata" >&2
        [[ -f "$temp_headers" ]] && rm -f "$temp_headers"
        return 1
    fi
    
    # Upload file content
    echo -e "    ${GRAY}Debug: Starting file upload to $upload_url${NC}" >&2
    local response
    local curl_exit_code
    response=$(curl -s -X PUT "$upload_url" \
        -H "Authorization: Bearer $ACCESS_TOKEN" \
        -H "Content-Type: application/octet-stream" \
        --data-binary "@$file_path" \
        -w "%{http_code}")
    curl_exit_code=$?
    
    echo -e "    ${GRAY}Debug: curl exit code: $curl_exit_code${NC}" >&2
    
    if [[ $curl_exit_code -ne 0 ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} curl failed for: $filename (exit code: $curl_exit_code)" >&2
        return 1
    fi
    
    # Extract HTTP status code (last 3 characters)
    local http_code="${response: -3}"
    local json_response="${response%???}"  # Remove last 3 characters (HTTP code)
    echo -e "    ${GRAY}Debug: Response length: ${#response} chars${NC}" >&2
    
    local file_id=$(echo "$json_response" | jq -r '.id // empty' 2>/dev/null)
    echo -e "    ${GRAY}Debug: Upload complete for $filename, HTTP: $http_code${NC}" >&2
    
    if [[ -n "$file_id" && "$file_id" != "null" && "$file_id" != "empty" ]]; then
        echo -e "    ${GRAY}Debug: Successfully got file ID: $file_id${NC}" >&2
        echo -e "    ${GRAY}Debug: upload_file_to_drive function returning 0${NC}" >&2
        return 0
    elif [[ "$http_code" == "200" || "$http_code" == "201" ]]; then
        # Sometimes the response might not have JSON but upload succeeded
        echo -e "    ${GRAY}Debug: Upload succeeded based on HTTP code${NC}" >&2
        echo -e "    ${GRAY}Debug: upload_file_to_drive function returning 0 (no JSON)${NC}" >&2
        return 0
    else
        echo -e "${RED}${ERROR_SYMBOL}${NC} Upload failed for: $filename (HTTP: $http_code)" >&2
        echo "Debug: Upload URL: $upload_url" >&2
        echo "Debug: Response: $json_response" >&2
        echo -e "    ${GRAY}Debug: upload_file_to_drive function returning 1${NC}" >&2
        return 1
    fi
}

test_drive_connection() {
    echo -e "${PROCESSING_SYMBOL} Testing Google Drive connection..."
    
    local response=$(curl -s -H "Authorization: Bearer $ACCESS_TOKEN" \
        "$DRIVE_API_BASE/about?fields=user,storageQuota")
    
    local user_name=$(echo "$response" | jq -r '.user.displayName // empty')
    if [[ -n "$user_name" && "$user_name" != "null" ]]; then
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Connected as: $user_name"
        return 0
    else
        echo -e "${RED}${ERROR_SYMBOL}${NC} Connection test failed"
        echo "$response" | jq -r '.error.message // .error // .' >&2
        return 1
    fi
}

list_shared_drives() {
    echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Shared drive access requires full drive permissions"
    echo ""
    echo "Common causes of this error:"
    echo "• Your authentication token has insufficient permissions (drive.file vs drive scope)"
    echo "• The folder ID belongs to a shared drive but --shared-drive flag wasn't used"
    echo "• The folder doesn't exist or you don't have access to it"
    echo ""
    echo "To fix: Delete $TOKEN_FILE and re-run the script to get proper permissions."
}

verify_parent_folder() {
    local parent_id="$1"
    
    if [[ -z "$parent_id" ]]; then
        return 0  # No parent folder specified, upload to root
    fi
    
    echo -e "${PROCESSING_SYMBOL} Verifying parent folder access..."
    
    local supports_param=""
    if [[ "$SHARED_DRIVE" == "true" ]]; then
        supports_param="?supportsAllDrives=true&includeItemsFromAllDrives=true&fields=id,name,mimeType,parents,capabilities"
    else
        supports_param="?fields=id,name,mimeType,parents,capabilities"
    fi
    
    echo -e "${GRAY}Debug: API URL: $DRIVE_API_BASE/files/$parent_id$supports_param${NC}" >&2
    
    local response=$(curl -s -H "Authorization: Bearer $ACCESS_TOKEN" \
        "$DRIVE_API_BASE/files/$parent_id$supports_param")
    
    echo -e "${GRAY}Debug: API Response: $response${NC}" >&2
    
    local folder_name=$(echo "$response" | jq -r '.name // empty')
    local mime_type=$(echo "$response" | jq -r '.mimeType // empty')
    local error_message=$(echo "$response" | jq -r '.error.message // empty')
    
    if [[ -n "$error_message" && "$error_message" != "null" ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} Cannot access parent folder: $error_message"
        echo ""
        echo "Possible solutions:"
        echo "1. Verify the folder ID is correct: $parent_id"
        echo "2. Check if you have access to this folder"
        echo "3. If it's in a Shared Drive, add --shared-drive flag"
        echo "4. Re-authenticate to get proper permissions (delete $TOKEN_FILE and run again)"
        echo "5. Try without --parent to upload to your root Drive folder"
        echo ""
        echo "Let's check your accessible shared drives..."
        list_shared_drives
        return 1
    fi
    
    if [[ "$mime_type" != "application/vnd.google-apps.folder" ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} Parent ID is not a folder (type: $mime_type)"
        return 1
    fi
    
    echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Parent folder verified: $folder_name"
    return 0
}

upload_fasta_files() {
    local source_dir="$1"
    
    if [[ ! -d "$source_dir" ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} Directory not found: $source_dir"
        exit 1
    fi
    
    local fasta_files=($(find "$source_dir" -name "*_mito_sequences.fasta" -type f 2>/dev/null))
    if [[ ${#fasta_files[@]} -eq 0 ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} No FASTA files (*_mito_sequences.fasta) found in $source_dir"
        exit 1
    fi
    
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Found ${BOLD}${#fasta_files[@]}${NC} FASTA files to upload"
    
    # Debug: list all files found
    echo -e "${GRAY}Debug: Files found:${NC}" >&2
    for debug_i in "${!fasta_files[@]}"; do
        echo -e "${GRAY}  [$debug_i] ${fasta_files[$debug_i]}${NC}" >&2
    done
    
    # Test connection
    if ! test_drive_connection; then
        exit 1
    fi
    
    # Verify parent folder access if specified
    if [[ -n "$PARENT_FOLDER" ]]; then
        if ! verify_parent_folder "$PARENT_FOLDER"; then
            # If shared drive was specified, try without shared drive support as fallback
            if [[ "$SHARED_DRIVE" == "true" ]]; then
                echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Shared drive access failed. Retrying without shared drive support..."
                SHARED_DRIVE=false
                if ! verify_parent_folder "$PARENT_FOLDER"; then
                    echo -e "${RED}${ERROR_SYMBOL}${NC} Cannot access parent folder. Uploading to root instead."
                    PARENT_FOLDER=""
                fi
            else
                echo -e "${RED}${ERROR_SYMBOL}${NC} Cannot access parent folder. Uploading to root instead."
                PARENT_FOLDER=""
            fi
        fi
    fi
    
    # Use parent folder directly for uploads
    local upload_folder_id="$PARENT_FOLDER"
    local timestamp=$(date '+%Y%m%d_%H%M%S')
    
    if [[ -n "$PARENT_FOLDER" ]]; then
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Uploading directly to specified parent folder"
    else
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Uploading to your Google Drive root folder"
    fi
    
    # Create summary
    local summary_file="/tmp/upload_summary_${timestamp}.txt"
    cat > "$summary_file" <<EOF
Rodent Mitochondrial Sequences Upload
====================================
Upload Date: $(date)
Source Directory: $(realpath "$source_dir")
Total Files: ${#fasta_files[@]}
Target Folder ID: ${upload_folder_id:-"Root Drive"}

File List:
EOF
    
    for fasta_file in "${fasta_files[@]}"; do
        local filename=$(basename "$fasta_file")
        local filesize=$(ls -lh "$fasta_file" | awk '{print $5}')
        local seq_count=$(grep -c "^>" "$fasta_file" 2>/dev/null || echo "0")
        echo "  - ${filename} (${filesize}, ${seq_count} sequences)" >> "$summary_file"
    done
    
    # Upload summary
    echo -e "${PROCESSING_SYMBOL} Uploading summary..."
    if upload_file_to_drive "$summary_file" "$upload_folder_id"; then
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Summary uploaded"
    else
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Summary upload failed"
    fi
    
    # Upload FASTA files
    local success=0
    local failed=0
    
    echo -e "${PROCESSING_SYMBOL} Uploading FASTA files..."
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Processing ${#fasta_files[@]} files..."
    
    for i in "${!fasta_files[@]}"; do
        local fasta_file="${fasta_files[$i]}"
        local filename=$(basename "$fasta_file")
        local filesize=$(ls -lh "$fasta_file" | awk '{print $5}')
        
        echo -e "  ${PROCESSING_SYMBOL} ${filename} (${filesize}) [$(($i + 1))/${#fasta_files[@]}]"
        echo -e "    ${GRAY}Debug: Starting upload for file $((i + 1))${NC}" >&2
        
        # Continue with upload even if one fails
        echo -e "    ${GRAY}Debug: About to call upload_file_to_drive${NC}" >&2
        if upload_file_to_drive "$fasta_file" "$upload_folder_id"; then
            echo -e "    ${GREEN}${SUCCESS_SYMBOL}${NC} Success"
            echo -e "    ${GRAY}Debug: upload_file_to_drive returned success${NC}" >&2
            success=$((success + 1))
            echo -e "    ${GRAY}Debug: Success count incremented to $success${NC}" >&2
            echo -e "    ${GRAY}Debug: Upload completed for file $((i + 1))${NC}" >&2
        else
            echo -e "    ${RED}${ERROR_SYMBOL}${NC} Failed"
            echo -e "    ${GRAY}Debug: upload_file_to_drive returned failure${NC}" >&2
            failed=$((failed + 1))
            echo -e "    ${GRAY}Debug: Failed count incremented to $failed${NC}" >&2
            echo -e "    ${GRAY}Debug: Upload failed for file $((i + 1))${NC}" >&2
            # Don't exit, continue with next file
        fi
        
        echo -e "    ${GRAY}Debug: Sleeping 0.5s before next file${NC}" >&2
        # Small delay to avoid rate limiting
        sleep 0.5
        echo -e "    ${GRAY}Debug: About to continue to next iteration (current i=$i)${NC}" >&2
    done
    
    echo -e "${GRAY}Debug: For loop completed, processing results${NC}" >&2
    
    # Results
    echo -e "\n${CYAN}=== UPLOAD COMPLETE ===${NC}"
    echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Successful: ${BOLD}${success}${NC} files"
    [[ $failed -gt 0 ]] && echo -e "${RED}${ERROR_SYMBOL}${NC} Failed: ${BOLD}${failed}${NC} files"
    if [[ -n "$upload_folder_id" ]]; then
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Target folder ID: ${BOLD}${upload_folder_id}${NC}"
    else
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Target: Google Drive root folder"
    fi
    
    # Verify uploads
    if [[ -n "$upload_folder_id" ]]; then
    echo -e "\n${PROCESSING_SYMBOL} Verifying upload..."
        local supports_param=""
        if [[ "$SHARED_DRIVE" == "true" ]]; then
            supports_param="&supportsAllDrives=true"
        fi
        local verification_response=$(curl -s -H "Authorization: Bearer $ACCESS_TOKEN" \
            "$DRIVE_API_BASE/files?q='$upload_folder_id'+in+parents&fields=files(name)$supports_param")
        local remote_count=$(echo "$verification_response" | jq -r '.files | length')
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Found ${BOLD}${remote_count}${NC} files in target folder"
    fi
    
    # Cleanup
    rm -f "$summary_file"
    
    if [[ $failed -eq 0 ]]; then
        echo -e "\n${GREEN}${SUCCESS_SYMBOL}${NC} All files uploaded successfully!"
        return 0
    else
        echo -e "\n${YELLOW}${WARNING_SYMBOL}${NC} Some files failed to upload"
        return 1
    fi
}

# Parse command line arguments
parse_arguments() {
    local fasta_dir=""
    local client_secret_file="$DEFAULT_CLIENT_SECRET"
    local token_file="$DEFAULT_TOKEN_FILE"
    
    while [[ $# -gt 0 ]]; do
        case $1 in
            --client-secret)
                client_secret_file="$2"
                shift 2
                ;;
            --parent)
                PARENT_FOLDER="$2"
                shift 2
                ;;
            --shared-drive)
                SHARED_DRIVE=true
                shift
                ;;
            --token)
                token_file="$2"
                shift 2
                ;;
            -h|--help)
                show_help
                exit 0
                ;;
            -*)
                echo -e "${RED}${ERROR_SYMBOL}${NC} Unknown option: $1" >&2
                echo "Use --help for usage information" >&2
                exit 1
                ;;
            *)
                if [[ -z "$fasta_dir" ]]; then
                    fasta_dir="$1"
                else
                    echo -e "${RED}${ERROR_SYMBOL}${NC} Too many arguments" >&2
                    exit 1
                fi
                shift
                ;;
        esac
    done
    
    # Set defaults
    FASTA_DIR="${fasta_dir:-$DEFAULT_FASTA_DIR}"
    CLIENT_SECRET_FILE="$client_secret_file"
    TOKEN_FILE="$token_file"
}

show_help() {
    cat << EOF
Google Drive Upload Script for Rodent Mitochondrial Sequences

Usage: $0 [FASTA_DIRECTORY] [OPTIONS]

Arguments:
  FASTA_DIRECTORY         Directory containing *_mito_sequences.fasta files
                         Default: ./mito_fasta

Options:
  --client-secret PATH    Path to client_secret.json file
                         Default: ./client_secret.json
  --parent FOLDER_ID     Google Drive folder ID to upload into (optional)
  --shared-drive         Use if parent folder is in a Shared Drive
  --token PATH           Path to cached token file
                         Default: ./token.json
  -h, --help             Show this help message

This script:
  1. Authenticates with Google Drive using OAuth device flow
  2. Uploads all *_mito_sequences.fasta files directly to specified folder
  3. Creates an upload summary
  4. Verifies successful upload

Examples:
  $0                                    # Upload from ./mito_fasta
  $0 /path/to/results/mito_fasta       # Upload from custom directory
  $0 --parent 1ei-1UNkqdH_7kceDW2o... # Upload to specific folder
  $0 --shared-drive --parent 1ei-1U... # Upload to shared drive folder

First-time setup:
  The script will prompt you to authenticate with Google Drive on first run.
  Follow the on-screen instructions to authorize access.

EOF
}

# Main execution
main() {
    # Parse arguments
    parse_arguments "$@"
    
    print_header "GOOGLE DRIVE UPLOAD FOR RODENT MT SEQUENCES"
    
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Source directory: ${BOLD}$(realpath "$FASTA_DIR" 2>/dev/null || echo "$FASTA_DIR")${NC}"
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Client secret: ${BOLD}$CLIENT_SECRET_FILE${NC}"
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Token file: ${BOLD}$TOKEN_FILE${NC}"
    [[ -n "$PARENT_FOLDER" ]] && echo -e "${BLUE}${INFO_SYMBOL}${NC} Parent folder: ${BOLD}$PARENT_FOLDER${NC}"
    [[ "$SHARED_DRIVE" == "true" ]] && echo -e "${BLUE}${INFO_SYMBOL}${NC} Using Shared Drive support"
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Target: Google Drive folder (timestamped)"
    
    print_section "SETUP"
    check_dependencies
    setup_authentication "$CLIENT_SECRET_FILE" "$TOKEN_FILE"
    
    print_section "UPLOAD"
    upload_fasta_files "$FASTA_DIR"
}

# Run main function
main "$@"
