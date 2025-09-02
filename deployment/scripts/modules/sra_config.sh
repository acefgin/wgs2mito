#!/usr/bin/env bash
# SRA Configuration and Cache Management Module
# Handles SRA tools configuration, caching, and optimization

# Configure SRA tools to use mounted volume for caching (optimized approach)
setup_sra_configuration() {
    print_section "SRA CONFIGURATION"
    
    # Check if running in container with disabled SRA config
    if [[ -n "${VDB_CONFIG_NO_USER_SETTINGS:-}" ]] || [[ -n "${SRA_DISABLE_CACHE:-}" ]]; then
        echo -e "${BLUE}${INFO_SYMBOL}${NC} Container environment detected - using container SRA configuration..."
        echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} SRA cache configuration managed by container entrypoint"
        echo -e "  ${CYAN}Cache directory:${NC} ${SRA_CACHE:-$TMPDIR/sra-cache}"
        echo -e "  ${CYAN}fasterq-dump temp:${NC} ${FASTERQ_TEMP_DIR}"
        return 0
    fi
    
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Configuring SRA tools to use mounted volume for efficient caching..."

    # Create SRA settings file on mounted volume for proper cache management
    export NCBI_SETTINGS="${MOUNT}/.ncbi/user-settings.mkfg"
    mkdir -p "${MOUNT}/.ncbi" "${MOUNT}/ncbi-cache" "${MOUNT}/ncbi-cache-process"

    # Write optimized SRA settings file that pins cache to the mounted volume
    cat > "${NCBI_SETTINGS}" <<EOF
/repository/user/main/public/cache-enabled = "true"
/repository/user/main/public/root = "${MOUNT}/ncbi-cache"
/repository/user/main/local-root = "${MOUNT}/ncbi-cache-process"
/tools/prefetch/max_size = "150000000000"
EOF

    echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} Created SRA settings file: ${CYAN}${NCBI_SETTINGS}${NC}"

    # SRA runtime directories (all on the mount)
    export SRA_CACHEDIR="${MOUNT}/ncbi-cache-process"
    export NCBI_HOME="${MOUNT}"
    export VDB_ROOT="${MOUNT}/ncbi-cache-process"
    export SRA_NO_AUTO_DOWNLOAD=1
    export NCBI_VDB_QUALITY=R

    # Verify SRA configuration and show cache locations
    if command -v vdb-config >/dev/null 2>&1; then
        echo -e "  ${PROCESSING_SYMBOL} Verifying SRA configuration..."
        
        # Show current settings to confirm our configuration is active
        cache_root=$(vdb-config --list 2>/dev/null | grep '/repository/user/main/public/root' | cut -d'=' -f2 | tr -d ' "' 2>/dev/null || echo "not_set")
        if [[ "$cache_root" == *"${MOUNT}"* ]]; then
            echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} SRA cache properly configured on mounted volume: ${CYAN}$cache_root${NC}"
        else
            echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} SRA configuration may not be active, cache root: $cache_root"
        fi
    else
        echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} vdb-config not available, relying on NCBI_SETTINGS file"
    fi

    # Set process-specific cache directory for additional belt-and-suspenders
    SRA_CACHE_DIR="${MOUNT}/ncbi-cache-process/cache-$$"
    mkdir -p "$SRA_CACHE_DIR"
    export SRA_CACHE_DIR

    echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} Configured SRA tools to use mounted volume for all caching and temp operations"
    echo -e "    ${CYAN}Cache directory:${NC} ${MOUNT}/ncbi-cache"
    echo -e "    ${CYAN}Process cache:${NC} ${MOUNT}/ncbi-cache-process"
    echo -e "    ${CYAN}fasterq-dump temp:${NC} ${FASTERQ_TEMP_DIR}"
}

# Comprehensive cleanup function for SRA cache and temp files (optimized for mounted volume)
cleanup_sra_cache() {
    echo "  Cleaning up SRA cache and temporary files..."
    
    # Clean up process-specific cache directory (on mounted volume)
    rm -rf "${SRA_CACHE_DIR}" 2>/dev/null || true
    
    # Clean up fasterq-dump temp directories (on mounted volume)
    rm -rf "${FASTERQ_TEMP_DIR}/"* 2>/dev/null || true
    
    # Clean up any remaining process-specific temp directories
    rm -rf "${MOUNT}/ncbi-cache-process/cache-"* 2>/dev/null || true
    rm -rf "${MOUNT}/tmp/fasterq/"* 2>/dev/null || true
    
    # Clean up data access page cache files
    rm -f "${TMPDIR}/data_access_"*.html 2>/dev/null || true
    
    # Remove any temporary files that might have been created in /tmp (safety net)
    rm -rf /tmp/sra* 2>/dev/null || true
    rm -rf /tmp/ncbi* 2>/dev/null || true
    rm -rf /tmp/fasterq* 2>/dev/null || true
    rm -rf /tmp/*sam* 2>/dev/null || true
    rm -rf /tmp/*bam* 2>/dev/null || true
    
    # Clean up any old-style cache directories in the current working directory
    rm -rf ./sra 2>/dev/null || true
    rm -rf ./ncbi 2>/dev/null || true
    rm -rf ./.ncbi 2>/dev/null || true
    
    echo "  SRA cache cleanup completed (kept permanent cache on mounted volume)"
}

# Function to check NCBI data access page for alignment data availability
check_data_access_page() {
    local srr="$1"
    echo "  Checking NCBI data access page for $srr..."
    
    # Check if curl is available
    if ! command -v curl >/dev/null 2>&1; then
        echo "    ${YELLOW}${WARNING_SYMBOL}${NC} curl not available, cannot check data access page"
        return 2  # Return 2 to indicate method unavailable
    fi
    
    local data_access_url="https://trace.ncbi.nlm.nih.gov/Traces/?view=run_browser&acc=${srr}&display=data-access"
    local temp_page="${TMPDIR}/data_access_${srr}.html"
    
    # Download the data access page with timeout
    echo "    Fetching data access page..."
    if ! timeout 30 curl -s -L -o "$temp_page" "$data_access_url" 2>/dev/null; then
        echo "    ${YELLOW}${WARNING_SYMBOL}${NC} Failed to fetch data access page for $srr"
        rm -f "$temp_page"
        return 1
    fi
    
    # Check if page was downloaded successfully
    if [[ ! -s "$temp_page" ]]; then
        echo "    ${YELLOW}${WARNING_SYMBOL}${NC} Empty or invalid data access page for $srr"
        rm -f "$temp_page"
        return 1
    fi
    
    # Look for Original format section and alignment indicators
    local has_original_format=false
    local has_bam_files=false
    local s3_urls=()
    
    # Check for "Original format" section
    if grep -qi "original format" "$temp_page"; then
        has_original_format=true
        echo "    ✓ Found 'Original format' section"
    fi
    
    # Check for alignment file indicators (BAM, CRAM, SAM, etc.)
    # Be more specific to avoid false positives from JavaScript files
    local alignment_patterns="\.bam\b\|\.cram\b\|\.sam\b\|\.sra.*align\|original.*format.*bam\|original.*format.*cram"
    
    # Create a filtered version of the page without JavaScript/script content
    local filtered_content
    filtered_content=$(grep -v "\.js\|<script\|javascript" "$temp_page" 2>/dev/null || true)
    
    if echo "$filtered_content" | grep -qi "$alignment_patterns"; then
        has_bam_files=true
        
        # Identify specific file types found (check filtered content only)
        local found_types=()
        if echo "$filtered_content" | grep -qi "\.bam\b"; then
            found_types+=("BAM")
        fi
        if echo "$filtered_content" | grep -qi "\.cram\b"; then
            found_types+=("CRAM")
        fi
        if echo "$filtered_content" | grep -qi "\.sam\b"; then
            found_types+=("SAM")
        fi
        if echo "$filtered_content" | grep -qi "\.sra.*align"; then
            found_types+=("SRA-aligned")
        fi
        
        if [[ ${#found_types[@]} -gt 0 ]]; then
            echo "    ✓ Found alignment file indicators: ${found_types[*]}"
        else
            echo "    ✓ Found alignment file indicators"
        fi
    fi
    
    # Extract S3 URLs
    local s3_pattern='https://[^"]*\.s3\.amazonaws\.com[^"]*'
    while IFS= read -r url; do
        if [[ -n "$url" ]]; then
            s3_urls+=("$url")
            echo "    S3 URL found: $url"
        fi
    done < <(grep -oE "$s3_pattern" "$temp_page" 2>/dev/null || true)
    
    # Clean up temporary file
    rm -f "$temp_page"
    
    # Export S3 URLs for potential use
    if [[ ${#s3_urls[@]} -gt 0 ]]; then
        export "S3_URLS_${srr//-/_}"="${s3_urls[*]}"
    fi
    
    # Determine if alignment data is available
    if [[ "$has_original_format" == "true" ]] && [[ "$has_bam_files" == "true" ]]; then
        echo "    ✓ Alignment data appears to be available for $srr"
        return 0
    elif [[ "$has_original_format" == "true" ]] || [[ "$has_bam_files" == "true" ]]; then
        echo "    ? Partial alignment indicators found for $srr"
        return 0  # Assume available with partial indicators
    else
        echo "    ✗ No alignment data indicators found for $srr"
        return 1
    fi
}

# Function to check if SRA alignments are available and cache header info
check_sra_alignments() {
    local srr="$1"
    echo "  Checking if SRA alignments are available for $srr..."
    
    # First try checking the data access page (faster and more reliable)
    if check_data_access_page "$srr"; then
        echo "    ${GREEN}${SUCCESS_SYMBOL}${NC} Data access page indicates alignment data available"
        return 0
    elif [[ $? -eq 2 ]]; then
        echo "    ${BLUE}${INFO_SYMBOL}${NC} Data access page check unavailable, falling back to sam-dump test"
    else
        echo "    ${YELLOW}${WARNING_SYMBOL}${NC} Data access page indicates no alignment data, will verify with sam-dump"
    fi
    
    # Check if sam-dump is available (with fallback to direct command check)
    local sam_dump_available="${TOOL_sam_dump_AVAILABLE:-false}"
    if [[ "$sam_dump_available" != "true" ]]; then
        # Fallback: check if sam-dump command is directly available
        if command -v sam-dump >/dev/null 2>&1; then
            echo "  ${BLUE}${INFO_SYMBOL}${NC} sam-dump found via direct check (TOOL_sam_dump_AVAILABLE not set)"
            sam_dump_available="true"
        else
            echo "  sam-dump not available, assuming no SRA alignments"
            return 1
        fi
    fi
    
    # Optional: Skip alignment check if explicitly requested  
    if [[ "${SKIP_ALIGNMENT_CHECK:-false}" == "true" ]]; then
        echo "  ${YELLOW}${WARNING_SYMBOL}${NC} Skipping alignment check (SKIP_ALIGNMENT_CHECK=true)"
        echo "  ${BLUE}${INFO_SYMBOL}${NC} Will attempt sam-dump during processing with fallback to fasterq-dump"
        return 0  # Assume alignments available, let processing handle fallback
    fi
    
    # Create cache directory if it doesn't exist
    mkdir -p "${TMPDIR}/header_cache"
    local header_cache="${TMPDIR}/header_cache/${srr}_header.sam"
    
    # Method: Single header extraction with 120-second timeout, cache for later use
    # Use manual error handling (no strict mode)
    
    # Ensure we wait for the timeout command to complete fully
    local sam_dump_exit_code=0
    local temp_output="${header_cache}.tmp"
    
    echo "    Testing sam-dump header extraction (timeout: 120s)..."
    
    # Run sam-dump with timeout, capture exit code, and ensure completion
    sam_dump_exit_code=1
    
    # Create a temporary script to run sam-dump with proper process management
    # Force a proper network test by clearing cache and doing a substantial test
    local temp_script="${TMPDIR}/sam_dump_${srr}.sh"
    cat > "$temp_script" << 'EOF'
#!/bin/bash
set -o pipefail
srr="$1"
temp_output="$2"

# Simple header test with timeout
sam-dump -r "$srr" 2>/dev/null | head -50 > "$temp_output"
exit $?
EOF
    chmod +x "$temp_script"
    
    # Run with timeout and wait for completion
    if timeout 120 "$temp_script" "$srr" "$temp_output" </dev/null; then
        sam_dump_exit_code=$?
    else
        sam_dump_exit_code=$?
    fi
    
    # Clean up the temporary script
    rm -f "$temp_script"
    
    # Wait for any remaining processes and file operations to complete
    sleep 1
    
    # Check if we got output regardless of exit code
    if [[ -s "$temp_output" ]]; then
        mv "$temp_output" "$header_cache"
        sam_dump_exit_code=0
    else
        rm -f "$temp_output"
        sam_dump_exit_code=1
    fi
    
    # Check results only after ensuring sam-dump has fully completed
    if [[ $sam_dump_exit_code -eq 0 && -s "$header_cache" ]]; then
        # Check if header contains alignment indicators
        if grep -q "@SQ\|@HD" "$header_cache"; then
            echo "    ✓ SRA alignments detected for $srr"
            # Export cache location for later use by detect_mito_contigs
            export "HEADER_CACHE_${srr//-/_}"="$header_cache"
            return 0
        else
            rm -f "$header_cache"
        fi
    else
        rm -f "$header_cache"
    fi
    
    return 1
}

cleanup_failed_srr() {
    local srr="$1"
    echo "  Cleaning up partial files for $srr..."
    rm -f "$OUTDIR/bam/${srr}_mito.unsorted.bam"
    rm -f "$OUTDIR/bam/${srr}_mito.bam"
    rm -f "$OUTDIR/bam/${srr}_mito.bam.bai"
    rm -f "$OUTDIR/mito_fasta/${srr}_mito_sequences.fasta"
    # Clean up any SRA cache files that might have been created for this SRR
    rm -f "${SRA_CACHE_DIR}/${srr}"* 2>/dev/null || true
    rm -rf "./sra/${srr}"* 2>/dev/null || true
    # Clean up cached header file
    rm -f "${TMPDIR}/header_cache/${srr}_header.sam" 2>/dev/null || true
    # Clean up cached data access page
    rm -f "${TMPDIR}/data_access_${srr}.html" 2>/dev/null || true
}

# Function to clean up cached headers for successful SRRs
cleanup_header_cache() {
    local srr="$1"
    rm -f "${TMPDIR}/header_cache/${srr}_header.sam" 2>/dev/null || true
    unset "HEADER_CACHE_${srr//-/_}" 2>/dev/null || true
}

# Function to ask user permission for processing non-aligned SRRs
ask_user_permission() {
    local nonaligned_count="$1"
    echo ""
    echo "=================================================="
    echo "NON-ALIGNED SRRs DETECTED"
    echo "=================================================="
    echo "Found $nonaligned_count SRR entries without alignment data."
    echo "These will require using fasterq-dump to download and align reads,"
    echo "which is slower and requires more bandwidth."
    echo ""
    echo "Non-aligned SRRs list has been saved to: $OUTDIR/nonaligned_srrs.txt"
    echo ""
    echo "Would you like to process these non-aligned SRRs now? (y/N)"
    read -r response
    case "$response" in
        [yY]|[yY][eE][sS])
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

# Initialize SRA configuration and setup cleanup trap
initialize_sra() {
    setup_sra_configuration
    # Set up trap to clean up cache on script exit
    trap cleanup_sra_cache EXIT
}

# Export functions for use in other modules
export -f setup_sra_configuration
export -f cleanup_sra_cache
export -f check_data_access_page
export -f check_sra_alignments
export -f cleanup_failed_srr
export -f cleanup_header_cache
export -f ask_user_permission
export -f initialize_sra
