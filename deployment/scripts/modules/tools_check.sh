#!/usr/bin/env bash
# Tools Check and Setup Module
# Handles tool availability checking, validation, and setup

# Environment detection and activation for local testing
detect_and_activate_environment() {
    # Check if we're in a container (tools already in PATH)
    if command -v minimap2 >/dev/null 2>&1 && command -v samtools >/dev/null 2>&1; then
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Tools found in PATH (container environment)"
        return 0
    fi
    
    # Check if we're in local environment and need to activate micromamba
    if [[ -f "$HOME/.local/share/mamba/envs/mito_pipeline/bin/minimap2" ]]; then
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Local environment detected - tools need activation"
        
        # Check if micromamba is available
        if command -v micromamba >/dev/null 2>&1; then
            echo -e "${BLUE}${INFO_SYMBOL}${NC} Activating micromamba environment: mito_pipeline"
            # Note: Environment activation needs to be done at shell level
            # The calling script should run: micromamba activate mito_pipeline
            echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Please run: ${CYAN}micromamba activate mito_pipeline${NC}"
            echo -e "${YELLOW}${WARNING_SYMBOL}${NC} Or ensure this script runs in the activated environment"
            
            # Check if environment is already activated
            if [[ "$CONDA_DEFAULT_ENV" == "mito_pipeline" ]] || [[ "$MAMBA_DEFAULT_ENV" == "mito_pipeline" ]]; then
                echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} Environment already activated"
                return 0
            else
                return 1
            fi
        else
            echo -e "${RED}${ERROR_SYMBOL}${NC} micromamba not found - cannot activate environment"
            return 1
        fi
    fi
    
    echo -e "${RED}${ERROR_SYMBOL}${NC} Tools not found in container or local environment"
    return 1
}

# Function to check tool availability and cache results
check_tool_availability() {
    print_section "TOOL AVAILABILITY CHECK"
    
    # Ensure TOOLS_AVAILABLE array is declared
    if [[ ! -v TOOLS_AVAILABLE ]]; then
        declare -gA TOOLS_AVAILABLE
    fi
    
    local required_tools=("samtools" "bcftools")
    local sra_tools=("sam-dump" "sra-stat" "fasterq-dump" "vdb-dump")
    local aligners=("bwa" "minimap2")
    
    echo -e "${BOLD}Required Tools:${NC}"
    # Check required tools
    for tool in "${required_tools[@]}"; do
        if command -v "$tool" >/dev/null 2>&1; then
            TOOLS_AVAILABLE["$tool"]=true
            echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} $tool ${GRAY}(required)${NC}"
        else
            TOOLS_AVAILABLE["$tool"]=false
            echo -e "  ${RED}${ERROR_SYMBOL}${NC} $tool ${RED}NOT FOUND - REQUIRED!${NC}"
            echo -e "${BG_RED}${WHITE} FATAL ${NC} $tool is required for this pipeline. Please install it."
            exit 1
        fi
    done
    
    echo -e "\n${BOLD}SRA Tools:${NC}"
    # Check SRA tools
    for tool in "${sra_tools[@]}"; do
        if command -v "$tool" >/dev/null 2>&1; then
            TOOLS_AVAILABLE["$tool"]=true
            echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} $tool ${GRAY}(available)${NC}"
        else
            TOOLS_AVAILABLE["$tool"]=false
            echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} $tool ${GRAY}(not found)${NC}"
        fi
    done
    
    echo -e "\n${BOLD}Alignment Tools:${NC}"
    # Check aligners (at least one required for fallback)
    local aligner_found=false
    for aligner in "${aligners[@]}"; do
        if command -v "$aligner" >/dev/null 2>&1; then
            TOOLS_AVAILABLE["$aligner"]=true
            echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} $aligner ${GRAY}(for alignment)${NC}"
            aligner_found=true
        else
            TOOLS_AVAILABLE["$aligner"]=false
            echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} $aligner ${GRAY}(not found)${NC}"
        fi
    done
    
    if [[ "$aligner_found" == false ]]; then
        if [[ "$ENABLE_ALIGNMENT_MODE" == "true" ]]; then
            echo -e "  ${RED}${ERROR_SYMBOL}${NC} ${RED}No aligner found but alignment mode is enabled!${NC}"
            echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} ${YELLOW}Disabling alignment mode automatically${NC}"
            ENABLE_ALIGNMENT_MODE="false"
            log_warning "No aligner available - disabling alignment mode"
        else
            echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} ${YELLOW}No aligner found (running in alignment-free mode)${NC}"
            log_warning "No aligner available - running in alignment-free mode"
        fi
    else
        if [[ "$ENABLE_ALIGNMENT_MODE" == "true" ]]; then
            echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} ${GREEN}ALIGNMENT PIPELINE ACTIVE (Default)${NC} with $(echo "${aligners[@]}" | tr ' ' '/')${NC}"
            echo -e "  ${CYAN}Preferred aligner:${NC} ${BOLD}$PREFERRED_ALIGNER${NC} ${GRAY}(optimized for mitochondrial sequences)${NC}"
            echo -e "  ${CYAN}Alignment mode:${NC} ${BOLD}$ALIGNMENT_MODE${NC} ${GRAY}(adaptive = best accuracy)${NC}"
            echo -e "  ${CYAN}Subspecies reference:${NC} ${BOLD}$SUBSPECIES_REF${NC} ${GRAY}(auto-detection enabled)${NC}"
            echo -e "  ${BLUE}${INFO_SYMBOL}${NC} ${BLUE}Pipeline will align reads to subspecies-specific references for maximum accuracy${NC}"
        fi
    fi
    
    echo ""
}

# Parallel processing functions
check_parallel_availability() {
    if [[ "$ENABLE_PARALLEL" == "true" ]] && command -v parallel >/dev/null 2>&1; then
        echo -e "${GREEN}${SUCCESS_SYMBOL}${NC} GNU parallel available - parallel processing enabled"
        echo -e "  ${CYAN}Parallel jobs:${NC} ${BOLD}$PARALLEL_JOBS${NC}"
        echo -e "  ${CYAN}Threads per job:${NC} ${BOLD}$THREADS_PER_JOB${NC}"
        return 0
    else
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} GNU parallel not available or disabled - using sequential processing"
        ENABLE_PARALLEL=false
        return 1
    fi
}

# Safe command execution with error handling
safe_execute() {
    local description="$1"
    shift
    echo -e "  ${PROCESSING_SYMBOL} ${description}..."
    if "$@"; then
        echo -e "  ${GREEN}${SUCCESS_SYMBOL}${NC} ${description} completed"
        return 0
    else
        local exit_code=$?
        echo -e "  ${RED}${ERROR_SYMBOL}${NC} FAILED: ${description} (exit code: ${BOLD}$exit_code${NC})"
        return $exit_code
    fi
}

# Utility Functions for Pipeline Operations
###========================

# Simple disk-guard: wait until at least X GB free on the filesystem hosting TMPDIR
require_free_gb() {
  local need_gb="${1:-$MIN_FREE_GB}"
  while :; do
    local avail_gb
    avail_gb=$(df -PB1G "$TMPDIR" | awk 'NR==2{print $4}')
    if (( avail_gb >= need_gb )); then return 0; fi
    echo "[disk-guard] Waiting for free disk (need ${need_gb}G, have ${avail_gb}G) ..."
    sleep 30
  done
}

# Retry function with exponential backoff
retry() {
  local max="${1}"; shift
  local n=1
  until "$@"; do
    if (( n >= max )); then
      echo "[retry] All $max attempts failed for: $*"
      return 1
    fi
    local delay=$((n * RETRY_DELAY))
    echo "[retry] Attempt $n failed. Retrying in ${delay}s..."
    sleep "$delay"
    ((n++))
  done
}

# Check if we have enough disk space before starting
check_initial_disk_space() {
    local avail_gb
    avail_gb=$(df -PB1G "$TMPDIR" | awk 'NR==2{print $4}')
    if (( avail_gb < MIN_FREE_GB )); then
        echo "ERROR: Insufficient disk space. Need ${MIN_FREE_GB}G, have ${avail_gb}G"
        echo "Please free up disk space or adjust MIN_FREE_GB environment variable"
        exit 1
    fi
    echo "Disk space check: ${avail_gb}G available (need ${MIN_FREE_GB}G minimum)"
}

# Comprehensive reference setup with all subspecies references
setup_reference_index() {
    echo "[setup] Setting up reference genome indices..."
    
    # Create a writable reference cache directory
    local ref_cache_dir="$TMPDIR/reference_cache"
    mkdir -p "$ref_cache_dir"
    
    # Function to copy and index a single reference
    index_reference() {
        local ref_file="$1"
        local ref_name="$2"
        
        if [[ ! -f "$ref_file" ]]; then
            echo "[setup] Warning: Reference not found: $ref_file"
            return 1
        fi
        
        echo "[setup] Processing $ref_name reference: $(basename "$ref_file")"
        
        # Copy reference to writable cache directory
        local cached_ref="$ref_cache_dir/$(basename "$ref_file")"
        if [[ ! -f "$cached_ref" ]]; then
            echo "[setup]   Copying reference to writable cache..."
            cp "$ref_file" "$cached_ref"
            echo "[setup]   ✓ Reference copied to: $cached_ref"
        else
            echo "[setup]   ✓ Reference already cached: $cached_ref"
        fi
        
        # Create minimap2 index if missing
        if [[ ! -f "${cached_ref}.mmi" ]]; then
            echo "[setup]   Creating minimap2 index..."
            if minimap2 -d "${cached_ref}.mmi" "$cached_ref" 2>/dev/null; then
                echo "[setup]   ✓ Index created: ${cached_ref}.mmi"
            else
                echo "[setup]   ⚠ Warning: Failed to create minimap2 index"
                return 1
            fi
        else
            echo "[setup]   ✓ Index exists: ${cached_ref}.mmi"
        fi
        
        # Create doubled reference for circular edge mapping
        local ref2="${cached_ref%.fasta}.doubled.fasta"
        if [[ ! -f "$ref2" ]]; then
            echo "[setup]   Creating doubled reference for circular mapping..."
            cat "$cached_ref" "$cached_ref" > "$ref2"
            if minimap2 -d "${ref2}.mmi" "$ref2" 2>/dev/null; then
                echo "[setup]   ✓ Doubled reference index created: ${ref2}.mmi"
            else
                echo "[setup]   ⚠ Warning: Failed to create doubled reference index"
            fi
        else
            echo "[setup]   ✓ Doubled reference exists: ${ref2}.mmi"
        fi
        
        # Update the reference path to point to cached version
        if [[ "$ref_file" == "$REF" ]]; then
            export REF="$cached_ref"
        fi
    }
    
    # Only proceed if minimap2 is available
    if ! command -v minimap2 >/dev/null 2>&1; then
        echo "[setup] Warning: minimap2 not available, using references without pre-indexing"
        return 0
    fi
    
    # Index main reference
    index_reference "$REF" "main"
    
    # Index subspecies references if they exist
    local subspecies_refs=(
        "/pipeline/reference/NC_010339.1 M.m.musculus.fasta:musculus"
        "/pipeline/reference/NC_012387.1 M.m.castaneus.fasta:castaneus" 
        "/pipeline/reference/NC_006914.1 M.m.domesticus.fasta:domesticus"
        "reference/NC_010339.1 M.m.musculus.fasta:musculus"
        "reference/NC_012387.1 M.m.castaneus.fasta:castaneus"
        "reference/NC_006914.1 M.m.domesticus.fasta:domesticus"
    )
    
    for ref_spec in "${subspecies_refs[@]}"; do
        local ref_path="${ref_spec%:*}"
        local ref_name="${ref_spec#*:}"
        if [[ -f "$ref_path" ]]; then
            index_reference "$ref_path" "$ref_name"
        fi
    done
    
    echo "[setup] Reference indexing complete - cached references available in $ref_cache_dir"
}

# DEPRECATED: Old reference indexing function (replaced by comprehensive version above)
setup_reference_indexing() {
    echo "Note: Using comprehensive setup_reference_index() function instead"
    setup_reference_index
}

# Storage monitoring functions
check_storage_usage() {
    local location="$1"
    local description="$2"
    
    if [[ -d "$location" ]]; then
        local usage=$(df -h "$location" 2>/dev/null | tail -1 | awk '{print $5}' | sed 's/%//')
        local available=$(df -h "$location" 2>/dev/null | tail -1 | awk '{print $4}')
        local used_space=$(df -h "$location" 2>/dev/null | tail -1 | awk '{print $3}')
        
        echo -e "  ${INFO_SYMBOL} ${description}: ${BOLD}${used_space}${NC} used, ${BOLD}${available}${NC} available (${usage}% full)"
        
        # Warning thresholds
        if [[ $usage -gt 90 ]]; then
            echo -e "  ${RED}${WARNING_SYMBOL}${NC} ${RED}CRITICAL: ${description} is ${usage}% full!${NC}"
            return 2
        elif [[ $usage -gt 80 ]]; then
            echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} ${YELLOW}WARNING: ${description} is ${usage}% full${NC}"
            return 1
        fi
    else
        echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} Cannot check storage for $location (not accessible)"
    fi
    return 0
}

monitor_storage_usage() {
    echo -e "\n${CYAN}=== STORAGE USAGE MONITORING ===${NC}"
    
    check_storage_usage "/" "Root filesystem (/dev/root)"
    check_storage_usage "/tmp" "Temp directory"
    check_storage_usage "$TMPDIR" "Configured temp directory"
    
    if [[ -d "/mnt/data1" ]]; then
        check_storage_usage "/mnt/data1" "Large storage mount"
    fi
    
    if [[ -d "$OUTDIR" ]]; then
        check_storage_usage "$OUTDIR" "Output directory"
    fi
    
    # Check for any large files in /tmp that might be ours
    local large_tmp_files=$(find /tmp -maxdepth 2 -size +100M -type f 2>/dev/null | head -5)
    if [[ -n "$large_tmp_files" ]]; then
        echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} Large files found in /tmp:"
        echo "$large_tmp_files" | while read -r file; do
            local size=$(ls -lh "$file" 2>/dev/null | awk '{print $5}')
            echo -e "    ${GRAY}$file${NC} (${size})"
        done
    fi
    
    echo -e "${CYAN}==============================${NC}\n"
}

# Export tool availability to environment variables for parallel processing
export_tool_availability() {
    # Export TOOLS_AVAILABLE associative array for parallel processing
    # Since associative arrays can't be directly exported, we export each key-value pair
    for tool in "${!TOOLS_AVAILABLE[@]}"; do
        export "TOOL_${tool//-/_}_AVAILABLE=${TOOLS_AVAILABLE[$tool]}"
    done
}

# Initialize all tool checking
initialize_tools() {
    # First detect and ensure proper environment
    if ! detect_and_activate_environment; then
        echo -e "${RED}${ERROR_SYMBOL}${NC} Environment setup failed"
        echo -e "${YELLOW}${WARNING_SYMBOL}${NC} For local testing, please run: ${CYAN}micromamba activate mito_pipeline${NC}"
        exit 1
    fi
    
    check_tool_availability
    check_parallel_availability
    setup_reference_index  # Use the comprehensive version
    monitor_storage_usage
    export_tool_availability
}

# Export functions for use in other modules
export -f detect_and_activate_environment
export -f check_tool_availability
export -f check_parallel_availability
export -f safe_execute
export -f setup_reference_indexing  # Legacy compatibility
export -f setup_reference_index     # New comprehensive version
export -f check_storage_usage
export -f monitor_storage_usage
export -f export_tool_availability
export -f initialize_tools
export -f require_free_gb           # Utility functions
export -f retry
export -f check_initial_disk_space
