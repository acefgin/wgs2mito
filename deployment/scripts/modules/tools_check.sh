#!/usr/bin/env bash
# Tools Check and Setup Module
# Handles tool availability checking, validation, and setup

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

# Index reference once (with error handling) - only if reference file exists
setup_reference_indexing() {
    if [[ -f "$REF" ]]; then
        if ! safe_execute "Indexing reference genome" samtools faidx "$REF"; then
            echo "WARNING: Could not index reference genome, but continuing in alignment-free mode"
        else
            # Create a copy of reference with chrM name for alignment compatibility
            if ! sed 's/>NC_005089.1/>chrM/' "$REF" > "$OUTDIR/reference_chrM.fasta"; then
                echo "WARNING: Could not create chrM reference, but continuing in alignment-free mode"
            else
                if ! safe_execute "Indexing chrM reference" samtools faidx "$OUTDIR/reference_chrM.fasta"; then
                    echo "WARNING: Could not index chrM reference, but continuing in alignment-free mode"
                fi
            fi
        fi
    else
        echo "WARNING: Reference file not found at $REF - will use alignment-free fallback mode"
        echo "FALLBACK MODE: Skipping reference indexing (file not available)"
    fi

    # Note: For alignment mode, we use streaming alignment (no index creation needed)
    if [[ "$ENABLE_ALIGNMENT_MODE" == "true" ]]; then
        echo "ALIGNMENT PIPELINE: Using streaming alignment (no index pre-creation needed)"
    else
        echo "FALLBACK MODE: Skipping aligner operations (alignment disabled)"
    fi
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
    check_tool_availability
    check_parallel_availability
    setup_reference_indexing
    monitor_storage_usage
    export_tool_availability
}

# Export functions for use in other modules
export -f check_tool_availability
export -f check_parallel_availability
export -f safe_execute
export -f setup_reference_indexing
export -f check_storage_usage
export -f monitor_storage_usage
export -f export_tool_availability
export -f initialize_tools
