#!/usr/bin/env bash
# SRA Configuration and Cache Management Module
# Handles SRA tools configuration, caching, and optimization

# Configure SRA tools to use mounted volume for caching (optimized approach)
setup_sra_configuration() {
    print_section "SRA CONFIGURATION"
    echo -e "${BLUE}${INFO_SYMBOL}${NC} Configuring SRA tools to use mounted volume for efficient caching..."

    # Create SRA settings file on mounted volume for proper cache management
    export NCBI_SETTINGS="${MOUNT}/.ncbi/user-settings.mkfg"
    mkdir -p "${MOUNT}/.ncbi" "${MOUNT}/ncbi-cache" "${MOUNT}/ncbi-cache-process"

    # Write optimized SRA settings file that pins cache to the mounted volume
    cat > "${NCBI_SETTINGS}" <<EOF
/repository/user/main/public/cache-enabled = "true"
/repository/user/main/public/root = "${MOUNT}/ncbi-cache"
/repository/user/main/local-root = "${MOUNT}/ncbi-cache-process"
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

# Function to check if SRA alignments are available
check_sra_alignments() {
    local srr="$1"
    echo "  Checking if SRA alignments are available for $srr..."
    
    # Check if sam-dump is available
    local sam_dump_available="${TOOL_sam_dump_AVAILABLE:-false}"
    if [[ "$sam_dump_available" != "true" ]]; then
        echo "  sam-dump not available, assuming no SRA alignments"
        return 1
    fi
    
    # Docker environment detection and workaround
    if [[ -n "${KUBERNETES_SERVICE_HOST:-}" ]] || [[ -f "/.dockerenv" ]] || [[ "${container:-}" == "docker" ]]; then
        echo "  ${BLUE}${INFO_SYMBOL}${NC} Container environment detected"
        if [[ "${SKIP_ALIGNMENT_CHECK:-false}" == "true" ]]; then
            echo "  ${YELLOW}${WARNING_SYMBOL}${NC} Skipping alignment check (SKIP_ALIGNMENT_CHECK=true)"
            echo "  ${BLUE}${INFO_SYMBOL}${NC} Will attempt sam-dump during processing with fallback to fasterq-dump"
            return 0  # Assume alignments available, let processing handle fallback
        fi
    fi
    
    # Header extraction test (may take 2-3 minutes per SRR)
    echo "  Testing sam-dump header extraction (4 minute timeout)..."
    echo "  ${BLUE}${PROGRESS_SYMBOL}${NC} Please wait while verifying alignment data..."
    
    # Header check with realistic timeout for network access
    # Debug: Check if sam-dump is accessible
    if ! command -v sam-dump >/dev/null 2>&1; then
        echo "  ${RED}${ERROR_SYMBOL}${NC} sam-dump command not found in PATH during execution"
        echo "  ✗ No alignment data → will require fasterq-dump approach"
        return 1
    fi
    
    # Docker-specific: Test basic connectivity to NCBI first
    if command -v curl >/dev/null 2>&1; then
        if ! curl -s --connect-timeout 5 https://www.ncbi.nlm.nih.gov >/dev/null 2>&1; then
            echo "  ${YELLOW}${WARNING_SYMBOL}${NC} No internet connectivity to NCBI servers"
            echo "  ✗ No alignment data → will require fasterq-dump approach"
            return 1
        fi
    fi
    
    local header_output=""
    if header_output=$(timeout 240 sam-dump -r "$srr" 2>/dev/null | head -50); then
        # Check if we got any @SQ headers (alignment data)
        if echo "$header_output" | grep -q "^@SQ"; then
            local sq_count=$(echo "$header_output" | grep -c "^@SQ" || echo "0")
            echo "  ✓ Has alignment data ($sq_count reference sequences) → will use sam-dump approach"
            return 0
        fi
        
        # Check if we got any SAM data at all
        if echo "$header_output" | grep -q "^@HD"; then
            echo "  Found SAM header but no reference sequences → likely reads-only data"
        fi
    else
        local exit_code=$?
        if [[ $exit_code -eq 124 ]]; then
            echo "  ${YELLOW}${WARNING_SYMBOL}${NC} Header extraction timed out after 4 minutes"
        else
            echo "  ${YELLOW}${WARNING_SYMBOL}${NC} Header extraction failed (exit code: $exit_code)"
            # Debug: Test sam-dump directly without redirection
            echo "  ${BLUE}${INFO_SYMBOL}${NC} Testing sam-dump directly..."
            if sam-dump -r "$srr" >/dev/null 2>&1; then
                echo "  ${YELLOW}${WARNING_SYMBOL}${NC} sam-dump works directly but failed in pipeline"
            else
                local direct_exit=$?
                echo "  ${RED}${ERROR_SYMBOL}${NC} sam-dump also fails directly (exit code: $direct_exit)"
                
                # Docker-specific: Try alternative SRA access methods
                echo "  ${BLUE}${INFO_SYMBOL}${NC} Trying alternative SRA configuration..."
                if NCBI_SETTINGS="" VDB_CONFIG="" sam-dump -r "$srr" >/dev/null 2>&1; then
                    echo "  ${YELLOW}${WARNING_SYMBOL}${NC} sam-dump works with cleared configuration"
                    # Retry with cleared config
                    if header_output=$(NCBI_SETTINGS="" VDB_CONFIG="" timeout 240 sam-dump -r "$srr" 2>/dev/null | head -50); then
                        if echo "$header_output" | grep -q "^@SQ"; then
                            local sq_count=$(echo "$header_output" | grep -c "^@SQ" || echo "0")
                            echo "  ✓ Has alignment data ($sq_count reference sequences) → will use sam-dump approach"
                            return 0
                        fi
                    fi
                fi
            fi
        fi
    fi
    
    echo "  ✗ No alignment data → will require fasterq-dump approach"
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
export -f check_sra_alignments
export -f cleanup_failed_srr
export -f ask_user_permission
export -f initialize_sra
