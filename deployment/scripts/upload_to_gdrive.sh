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

# Debug logging configuration
DEBUG_LOG_FILE=""
DEBUG_ENABLED=true
VERBOSE_DEBUG=false

# Debug logging function - writes to file, optionally to terminal
debug_log() {
    if [[ "$DEBUG_ENABLED" == "true" && -n "$DEBUG_LOG_FILE" ]]; then
        echo "[$(date '+%H:%M:%S')] DEBUG: $*" >> "$DEBUG_LOG_FILE"
    fi
    if [[ "$VERBOSE_DEBUG" == "true" ]]; then
        echo -e "${GRAY}[$(date '+%H:%M:%S')] DEBUG: $*${NC}" >&2
    fi
}

# Trap for script exit and errors - now logs to file
trap 'debug_log "Script exiting with status $? from line $LINENO in function ${FUNCNAME[0]:-main}"; debug_log "Call stack: ${FUNCNAME[*]}"' EXIT
trap 'debug_log "Error at line $LINENO in function ${FUNCNAME[0]:-main}: last command returned $?"' ERR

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
SCOPES="https://www.googleapis.com/auth/drive.file"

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



setup_authentication() {
    local client_secret_file="$1"
    local token_file="$2"
    
    # Load client configuration
    load_client_info "$client_secret_file"
    
    # Try to use existing token
    if load_and_refresh_token "$token_file"; then
        return 0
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
    
    debug_log "upload_file_to_drive called for $filename"
    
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
        debug_log "API endpoint: $UPLOAD_API_BASE/files?uploadType=resumable$supports_param"
        debug_log "Metadata: $metadata"
        [[ -f "$temp_headers" ]] && rm -f "$temp_headers"
        return 1
    fi
    
    # Upload file content
    debug_log "Starting file upload to $upload_url"
    local response
    local curl_exit_code
    response=$(curl -s -X PUT "$upload_url" \
        -H "Authorization: Bearer $ACCESS_TOKEN" \
        -H "Content-Type: application/octet-stream" \
        --data-binary "@$file_path" \
        -w "%{http_code}")
    curl_exit_code=$?
    
    debug_log "curl exit code: $curl_exit_code"
    
    if [[ $curl_exit_code -ne 0 ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} curl failed for: $filename (exit code: $curl_exit_code)" >&2
        return 1
    fi
    
    # Extract HTTP status code (last 3 characters)
    local http_code="${response: -3}"
    local json_response="${response%???}"  # Remove last 3 characters (HTTP code)
    debug_log "Response length: ${#response} chars"
    
    local file_id=$(echo "$json_response" | jq -r '.id // empty' 2>/dev/null)
    debug_log "Upload complete for $filename, HTTP: $http_code"
    
    if [[ -n "$file_id" && "$file_id" != "null" && "$file_id" != "empty" ]]; then
        debug_log "Successfully got file ID: $file_id"
        debug_log "upload_file_to_drive function returning 0"
        return 0
    elif [[ "$http_code" == "200" || "$http_code" == "201" ]]; then
        # Sometimes the response might not have JSON but upload succeeded
        debug_log "Upload succeeded based on HTTP code"
        debug_log "upload_file_to_drive function returning 0 (no JSON)"
        return 0
    else
        echo -e "${RED}${ERROR_SYMBOL}${NC} Upload failed for: $filename (HTTP: $http_code)" >&2
        debug_log "Upload URL: $upload_url"
        debug_log "Response: $json_response"
        debug_log "upload_file_to_drive function returning 1"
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
    echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Cannot verify folder access with drive.file scope"
    echo ""
    echo "With drive.file scope (used for security), this script can only:"
    echo "• Access files it creates"
    echo "• Upload to shared drives if you provide the correct folder ID"
    echo "• Cannot list or verify existing folders you didn't create"
    echo ""
    echo "If the folder ID is correct, uploads should still work."
}

verify_parent_folder() {
    local parent_id="$1"
    
    if [[ -z "$parent_id" ]]; then
        return 0  # No parent folder specified, upload to root
    fi
    
    # With drive.file scope, we cannot verify access to existing folders in shared drives
    # But we can still upload to them if we have the correct folder ID
    if [[ "$SHARED_DRIVE" == "true" ]]; then
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Shared drive folder specified. Cannot verify access with drive.file scope."
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Will attempt upload directly to folder ID: $parent_id"
        return 0
    fi
    
    echo -e "${PROCESSING_SYMBOL} Verifying parent folder access..."
    
    local supports_param="?fields=id,name,mimeType,parents,capabilities"
    
    debug_log "API URL: $DRIVE_API_BASE/files/$parent_id$supports_param"
    
    local response=$(curl -s -H "Authorization: Bearer $ACCESS_TOKEN" \
        "$DRIVE_API_BASE/files/$parent_id$supports_param")
    
    debug_log "API Response: $response"
    
    local folder_name=$(echo "$response" | jq -r '.name // empty')
    local mime_type=$(echo "$response" | jq -r '.mimeType // empty')
    local error_message=$(echo "$response" | jq -r '.error.message // empty')
    
    if [[ -n "$error_message" && "$error_message" != "null" ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} Cannot access parent folder: $error_message"
        echo ""
        echo "Possible solutions:"
        echo "1. Verify the folder ID is correct: $parent_id"
        echo "2. Check if you have access to this folder"
        echo "3. If it's in a Shared Drive, add --shared-drive flag and try again"
        echo "4. Try without --parent to upload to your root Drive folder"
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
    
    # Find all uploadable files (FASTA, logs, TSV, etc.)
    local all_files=()
    local fasta_files=($(find "$source_dir" -name "*.fasta" -o -name "*.fa" -type f 2>/dev/null))
    local log_files=($(find "$source_dir" -name "*.log" -o -name "*.txt" -type f 2>/dev/null))
    local data_files=($(find "$source_dir" -name "*.tsv" -o -name "*.csv" -type f 2>/dev/null))
    local other_files=($(find "$source_dir" -name "*.bam" -o -name "*.vcf" -o -name "*.vcf.gz" -o -name "*.bcf" -o -name "*.bai" -o -name "*.tbi" -o -name "*.csi" -type f 2>/dev/null))
    
    # Combine all file arrays
    all_files=("${fasta_files[@]}" "${log_files[@]}" "${data_files[@]}" "${other_files[@]}")
    
    if [[ ${#all_files[@]} -eq 0 ]]; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} No uploadable files found in $source_dir"
        exit 1
    fi
    
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Found ${BOLD}${#all_files[@]}${NC} files to upload"
    echo -e "${BLUE}${INFO_SYMBOL}${NC}   - FASTA files: ${#fasta_files[@]}"
    echo -e "${BLUE}${INFO_SYMBOL}${NC}   - Log/Text files: ${#log_files[@]}"
    echo -e "${BLUE}${INFO_SYMBOL}${NC}   - Data files (TSV/CSV): ${#data_files[@]}"
    echo -e "${BLUE}${INFO_SYMBOL}${NC}   - Other files (BAM/VCF): ${#other_files[@]}"
    
    # Debug: list all files found
    debug_log "Files found:"
    for debug_i in "${!all_files[@]}"; do
        debug_log "  [$debug_i] ${all_files[$debug_i]}"
    done
    
    # Test connection
    if ! test_drive_connection; then
        exit 1
    fi
    
    # Verify parent folder access if specified
    if [[ -n "$PARENT_FOLDER" ]]; then
        if ! verify_parent_folder "$PARENT_FOLDER"; then
            # For regular folders (not shared drives), if verification fails, fall back to root
            if [[ "$SHARED_DRIVE" != "true" ]]; then
                echo -e "${RED}${ERROR_SYMBOL}${NC} Cannot access parent folder. Uploading to root instead."
                PARENT_FOLDER=""
            fi
            # For shared drives, we skip verification but still attempt upload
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
    
    # Initialize debug logging to summary file
    DEBUG_LOG_FILE="$summary_file"
    
    cat > "$summary_file" <<EOF
Rodent Mitochondrial Sequences Upload
====================================
Upload Date: $(date)
Source Directory: $(realpath "$source_dir")
Total Files: ${#all_files[@]}
Target Folder ID: ${upload_folder_id:-"Root Drive"}
Shared Drive Mode: $SHARED_DRIVE

File List:
EOF
    
    for upload_file in "${all_files[@]}"; do
        local filename=$(basename "$upload_file")
        local filesize=$(ls -lh "$upload_file" | awk '{print $5}')
        local file_type="unknown"
        local extra_info=""
        
        # Determine file type and get relevant info
        case "$filename" in
            *.fasta|*.fa)
                file_type="FASTA"
                local seq_count=$(grep -c "^>" "$upload_file" 2>/dev/null || echo "0")
                extra_info=", ${seq_count} sequences"
                ;;
            *.tsv|*.csv)
                file_type="Data"
                local line_count=$(wc -l < "$upload_file" 2>/dev/null || echo "0")
                extra_info=", ${line_count} lines"
                ;;
            *.log|*.txt)
                file_type="Log/Text"
                local line_count=$(wc -l < "$upload_file" 2>/dev/null || echo "0")
                extra_info=", ${line_count} lines"
                ;;
            *.bam)
                file_type="BAM"
                ;;
            *.vcf|*.vcf.gz|*.bcf)
                file_type="VCF"
                ;;
            *.bai|*.tbi|*.csi)
                file_type="Index"
                ;;
        esac
        
        echo "  - ${filename} (${filesize}, ${file_type}${extra_info})" >> "$summary_file"
    done
    
    # Add debug section to summary
    echo "" >> "$summary_file"
    echo "=====================================" >> "$summary_file"
    echo "DEBUG LOG" >> "$summary_file"
    echo "=====================================" >> "$summary_file"
    
    # Upload summary
    echo -e "${PROCESSING_SYMBOL} Uploading summary..."
    if upload_file_to_drive "$summary_file" "$upload_folder_id"; then
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Summary uploaded"
    else
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Summary upload failed"
    fi
    
    # Upload all files
    local success=0
    local failed=0
    
    echo -e "${PROCESSING_SYMBOL} Uploading all files..."
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Processing ${#all_files[@]} files..."
    
    for i in "${!all_files[@]}"; do
        local upload_file="${all_files[$i]}"
        local filename=$(basename "$upload_file")
        local filesize=$(ls -lh "$upload_file" | awk '{print $5}')
        
        echo -e "  ${PROCESSING_SYMBOL} ${filename} (${filesize}) [$(($i + 1))/${#all_files[@]}]"
        debug_log "Starting upload for file $((i + 1))"
        
        # Continue with upload even if one fails
        debug_log "About to call upload_file_to_drive"
        if upload_file_to_drive "$upload_file" "$upload_folder_id"; then
            echo -e "    ${GREEN}${SUCCESS_SYMBOL}${NC} Success"
            debug_log "upload_file_to_drive returned success"
            success=$((success + 1))
            debug_log "Success count incremented to $success"
            debug_log "Upload completed for file $((i + 1))"
        else
            echo -e "    ${RED}${ERROR_SYMBOL}${NC} Failed"
            debug_log "upload_file_to_drive returned failure"
            failed=$((failed + 1))
            debug_log "Failed count incremented to $failed"
            debug_log "Upload failed for file $((i + 1))"
            # Don't exit, continue with next file
        fi
        
        debug_log "Sleeping 0.5s before next file"
        # Small delay to avoid rate limiting
        sleep 0.5
        debug_log "About to continue to next iteration (current i=$i)"
    done
    
    debug_log "For loop completed, processing results"
    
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
    
    # Add final debug summary
    debug_log "Upload session completed - Success: $success, Failed: $failed"
    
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
            --verbose-debug)
                VERBOSE_DEBUG=true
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
  --verbose-debug        Show debug output in terminal (saved to summary by default)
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
