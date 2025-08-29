#!/usr/bin/env bash
# Mitochondrial Extraction Pipeline Cache Cleanup Script
# Safely removes cache files, temporary files, and intermediate outputs
# from SRA tools, sam-dump, minimap2, and other pipeline components

set -euo pipefail

# Color definitions for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Symbols for clear messaging
SUCCESS_SYMBOL="✓"
WARNING_SYMBOL="⚠"
INFO_SYMBOL="ℹ"
ERROR_SYMBOL="✗"
CLEAN_SYMBOL="🧹"

print_section() {
    echo -e "\n${BLUE}===========================================${NC}"
    echo -e "${BLUE} $1${NC}"
    echo -e "${BLUE}===========================================${NC}"
}

print_subsection() {
    echo -e "\n${CYAN}--- $1 ---${NC}"
}

# Default values
DRY_RUN=false
VERBOSE=false
FORCE=false
KEEP_RECENT=false

# Help function
show_help() {
    cat << EOF
Mitochondrial Extraction Pipeline Cache Cleanup

Usage: $0 [OPTIONS]

OPTIONS:
    -d, --dry-run       Show what would be deleted without actually deleting
    -v, --verbose       Show detailed information about files being processed
    -f, --force         Skip confirmation prompts
    -k, --keep-recent   Keep files modified in the last 24 hours
    -h, --help          Show this help message

DESCRIPTION:
    This script cleans up cache files and temporary data created by the
    mitochondrial extraction pipeline, including:
    
    • SRA cache files (.sra, sra_cache directories)
    • Temporary directories (samtools, fasterq-dump, minimap2)
    • Intermediate BAM/SAM files and indices
    • Parallel processing logs and job files
    • Tool-specific cache and temporary files

EXAMPLES:
    $0 --dry-run        # Preview what would be cleaned
    $0 --force          # Clean everything without prompts
    $0 --keep-recent    # Keep files from the last 24 hours
    $0 -v -k            # Verbose output, keep recent files

EOF
}

# Parse command line arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        -d|--dry-run)
            DRY_RUN=true
            shift
            ;;
        -v|--verbose)
            VERBOSE=true
            shift
            ;;
        -f|--force)
            FORCE=true
            shift
            ;;
        -k|--keep-recent)
            KEEP_RECENT=true
            shift
            ;;
        -h|--help)
            show_help
            exit 0
            ;;
        *)
            echo -e "${RED}${ERROR_SYMBOL} Unknown option: $1${NC}"
            show_help
            exit 1
            ;;
    esac
done

# Function to safely remove files/directories
safe_remove() {
    local target="$1"
    local description="$2"
    
    if [[ ! -e "$target" ]]; then
        if [[ "$VERBOSE" == "true" ]]; then
            echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} Not found: $target"
        fi
        return 0
    fi
    
    # Check if we should keep recent files
    if [[ "$KEEP_RECENT" == "true" ]]; then
        if find "$target" -newermt "1 day ago" | read; then
            if [[ "$VERBOSE" == "true" ]]; then
                echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} Keeping recent: $target"
            fi
            return 0
        fi
    fi
    
    if [[ "$DRY_RUN" == "true" ]]; then
        echo -e "  ${CYAN}[DRY RUN]${NC} Would remove: $target ($description)"
        return 0
    fi
    
    if [[ -d "$target" ]]; then
        local size=$(du -sh "$target" 2>/dev/null | cut -f1 || echo "unknown")
        echo -e "  ${CLEAN_SYMBOL} Removing directory: $target ($description) - Size: $size"
        rm -rf "$target"
    elif [[ -f "$target" ]]; then
        local size=$(ls -lh "$target" 2>/dev/null | awk '{print $5}' || echo "unknown")
        echo -e "  ${CLEAN_SYMBOL} Removing file: $target ($description) - Size: $size"
        rm -f "$target"
    fi
}

# Function to clean cache files with pattern matching
clean_pattern() {
    local base_dir="$1"
    local pattern="$2"
    local description="$3"
    
    if [[ ! -d "$base_dir" ]]; then
        if [[ "$VERBOSE" == "true" ]]; then
            echo -e "  ${YELLOW}${WARNING_SYMBOL}${NC} Directory not found: $base_dir"
        fi
        return 0
    fi
    
    find "$base_dir" -name "$pattern" -type f 2>/dev/null | while read -r file; do
        safe_remove "$file" "$description"
    done
    
    find "$base_dir" -name "$pattern" -type d 2>/dev/null | while read -r dir; do
        safe_remove "$dir" "$description"
    done
}

# Calculate total space that would be freed
calculate_space() {
    echo -e "\n${BLUE}${INFO_SYMBOL} Calculating disk space usage...${NC}"
    
    local total_size=0
    
    # SRA cache directories - check if they exist first
    for pattern in "/tmp/pipeline_dev_test_*" "/tmp/sra-cache*"; do
        for cache_dir in $pattern; do
            if [[ -d "$cache_dir" ]]; then
                local size=$(du -sb "$cache_dir" 2>/dev/null | cut -f1 || echo "0")
                total_size=$((total_size + size))
                if [[ "$VERBOSE" == "true" ]]; then
                    echo -e "    Found cache directory: $cache_dir ($(du -sh "$cache_dir" 2>/dev/null | cut -f1))"
                fi
            fi
        done
    done
    
    # User NCBI directories
    for ncbi_dir in "$HOME/.ncbi" "$HOME/ncbi"; do
        if [[ -d "$ncbi_dir" ]]; then
            local size=$(du -sb "$ncbi_dir" 2>/dev/null | cut -f1 || echo "0")
            total_size=$((total_size + size))
            if [[ "$VERBOSE" == "true" ]]; then
                echo -e "    Found NCBI directory: $ncbi_dir ($(du -sh "$ncbi_dir" 2>/dev/null | cut -f1))"
            fi
        fi
    done
    
    # SRA files
    local sra_count=0
    while IFS= read -r -d '' file; do
        if [[ -f "$file" ]]; then
            local size=$(stat -c%s "$file" 2>/dev/null || echo "0")
            total_size=$((total_size + size))
            ((sra_count++))
            if [[ "$VERBOSE" == "true" ]]; then
                echo -e "    Found SRA file: $file ($(ls -lh "$file" 2>/dev/null | awk '{print $5}'))"
            fi
        fi
    done < <(find /tmp "$HOME" -name "*.sra" -type f -print0 2>/dev/null)
    
    if [[ $sra_count -gt 0 ]]; then
        echo -e "  ${CYAN}Found $sra_count SRA files${NC}"
    fi
    
    # Convert to human readable
    if [[ $total_size -gt 1073741824 ]]; then  # > 1GB
        printf "  ${CYAN}Estimated space to be freed: %.2fGB${NC}\n" "$((total_size * 100 / 1073741824))e-2"
    elif [[ $total_size -gt 1048576 ]]; then  # > 1MB
        printf "  ${CYAN}Estimated space to be freed: %.2fMB${NC}\n" "$((total_size * 100 / 1048576))e-2"
    elif [[ $total_size -gt 1024 ]]; then  # > 1KB
        printf "  ${CYAN}Estimated space to be freed: %.2fKB${NC}\n" "$((total_size * 100 / 1024))e-2"
    else
        echo -e "  ${CYAN}Estimated space to be freed: ${total_size} bytes${NC}"
    fi
}

# Main cleanup function
main_cleanup() {
    print_section "MITOCHONDRIAL PIPELINE CACHE CLEANUP"
    
    if [[ "$DRY_RUN" == "true" ]]; then
        echo -e "${CYAN}${INFO_SYMBOL} Running in DRY RUN mode - no files will be deleted${NC}"
    fi
    
    if [[ "$KEEP_RECENT" == "true" ]]; then
        echo -e "${CYAN}${INFO_SYMBOL} Keeping files modified in the last 24 hours${NC}"
    fi
    
    # Show disk usage before cleanup
    calculate_space
    
    # Confirmation prompt (unless --force is used)
    if [[ "$FORCE" != "true" && "$DRY_RUN" != "true" ]]; then
        echo -e "\n${YELLOW}${WARNING_SYMBOL} This will permanently delete cache files and temporary data.${NC}"
        read -p "Do you want to continue? (y/N): " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            echo -e "${YELLOW}${WARNING_SYMBOL} Cleanup cancelled by user.${NC}"
            exit 0
        fi
    fi
    
    print_subsection "Cleaning SRA Cache Files"
    
    # 1. SRA cache directories from pipeline temp directories
    clean_pattern "/tmp" "pipeline_dev_test_*" "Pipeline development test directories"
    clean_pattern "/tmp" "sra-cache*" "Temporary SRA cache directories"
    
    # 2. User NCBI cache directories
    safe_remove "$HOME/.ncbi" "User NCBI settings and cache"
    safe_remove "$HOME/ncbi" "User NCBI directory"
    
    # 3. SRA files in common locations
    clean_pattern "/tmp" "*.sra" "SRA data files in /tmp"
    clean_pattern "$HOME" "*.sra" "SRA data files in home directory"
    
    # 4. Mounted storage SRA cache (if accessible)
    for mount_point in "/mnt/data" "/mnt/data1" "/pipeline/results"; do
        if [[ -d "$mount_point" ]]; then
            safe_remove "$mount_point/sra_cache" "SRA cache on mounted storage"
            safe_remove "$mount_point/ncbi-cache" "NCBI cache on mounted storage"
            safe_remove "$mount_point/ncbi-cache-process" "NCBI process cache on mounted storage"
        fi
    done
    
    print_subsection "Cleaning Temporary Directories"
    
    # 5. Tool-specific temporary directories
    clean_pattern "/tmp" "samtools*" "samtools temporary files"
    clean_pattern "/tmp" "fasterq-dump*" "fasterq-dump temporary files"
    clean_pattern "/tmp" "minimap2*" "minimap2 temporary files"
    clean_pattern "/tmp" "*_sort" "BAM sorting temporary files"
    
    # 6. Pipeline-specific temp directories  
    for mount_point in "/mnt/data" "/mnt/data1" "/pipeline/results"; do
        if [[ -d "$mount_point" ]]; then
            safe_remove "$mount_point/temp" "Pipeline temporary directory"
            safe_remove "$mount_point/tmp" "General temporary directory"
            clean_pattern "$mount_point" "samtools" "samtools temp on mounted storage"
            clean_pattern "$mount_point" "sra" "SRA temp on mounted storage"
            clean_pattern "$mount_point" "parallel" "parallel processing temp"
            clean_pattern "$mount_point" "monitor" "monitoring temp files"
        fi
    done
    
    print_subsection "Cleaning Intermediate Files"
    
    # 7. Intermediate BAM/SAM files (only unsorted/temporary ones)
    clean_pattern "/tmp" "*mito.unsorted.bam" "Unsorted BAM files"
    clean_pattern "/tmp" "*.sam.tmp" "Temporary SAM files"
    clean_pattern "/tmp" "mt.name.bam" "Temporary mitochondrial BAM files"
    clean_pattern "/tmp" "map.sorted.bam*" "Temporary sorted BAM files"
    clean_pattern "/tmp" "map.dedup.bam*" "Temporary deduplicated BAM files"
    
    # 8. FASTQ temporary files
    clean_pattern "/tmp" "*.fq.gz" "Temporary compressed FASTQ files"
    clean_pattern "/tmp" "R1.fq" "Temporary R1 FASTQ files"
    clean_pattern "/tmp" "R2.fq" "Temporary R2 FASTQ files"
    clean_pattern "/tmp" "S.fq" "Temporary singleton FASTQ files"
    
    print_subsection "Cleaning Parallel Processing Files"
    
    # 9. Parallel processing logs and job files
    clean_pattern "/tmp" "job_*_debug.log" "Parallel job debug logs"
    clean_pattern "/tmp" "job_*_success.log" "Parallel job success logs"
    clean_pattern "/tmp" "job_*_error.log" "Parallel job error logs"
    clean_pattern "/tmp" "job_*_status.txt" "Parallel job status files"
    clean_pattern "/tmp" "parallel_*.log" "GNU parallel log files"
    clean_pattern "/tmp" "*_jobs.txt" "Job input files"
    clean_pattern "/tmp" ".*_counter" "Parallel processing counters"
    clean_pattern "/tmp" ".*_srrs_array" "SRR array files"
    clean_pattern "/tmp" ".progress_marker" "Progress marker files"
    
    print_subsection "Cleaning Tool Indices and References"
    
    # 10. Minimap2 indices (doubled references)
    clean_pattern "/tmp" "*.doubled.fasta" "Doubled reference files"
    clean_pattern "/tmp" "*.doubled.fasta.mmi" "Doubled reference indices"
    clean_pattern "/tmp" "adjusted_ref.fasta*" "Adjusted reference files"
    
    # 11. VCF temporary files
    clean_pattern "/tmp" "mt.vcf.gz*" "Temporary VCF files"
    clean_pattern "/tmp" "mt.norm.vcf.gz*" "Normalized VCF files"
    clean_pattern "/tmp" "mt.consensus.fasta" "Temporary consensus files"
    
    print_subsection "Cleaning Job-Specific Directories"
    
    # 12. Job-specific temporary directories (pattern: TMPDIR/SRR_$$)
    clean_pattern "/tmp" "SRR[0-9]*_[0-9]*" "Job-specific SRR directories"
    
    # Clean up any remaining empty directories
    find /tmp -type d -empty -name "*sra*" -o -name "*samtools*" -o -name "*pipeline*" 2>/dev/null | while read -r empty_dir; do
        safe_remove "$empty_dir" "Empty cache directory"
    done
    
    print_section "CLEANUP COMPLETE"
    
    if [[ "$DRY_RUN" == "true" ]]; then
        echo -e "${CYAN}${INFO_SYMBOL} Dry run completed. Use --force to perform actual cleanup.${NC}"
    else
        echo -e "${GREEN}${SUCCESS_SYMBOL} Pipeline cache cleanup completed successfully!${NC}"
        
        # Show current disk usage
        echo -e "\n${BLUE}${INFO_SYMBOL} Current disk usage:${NC}"
        df -h /tmp /home/cxl 2>/dev/null | grep -E "(Filesystem|/tmp|/home)" || true
    fi
}

# Check if script is being run with appropriate permissions
if [[ "$EUID" -eq 0 ]]; then
    echo -e "${YELLOW}${WARNING_SYMBOL} Running as root. This script is designed to clean user-level cache files.${NC}"
    read -p "Continue anyway? (y/N): " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        exit 1
    fi
fi

# Run main cleanup
main_cleanup

# Final recommendations
cat << EOF

${BLUE}${INFO_SYMBOL} RECOMMENDATIONS:${NC}

1. ${CYAN}Regular Cleanup:${NC} Run this script periodically to prevent cache buildup
   Example: $0 --keep-recent --force

2. ${CYAN}Monitor Disk Usage:${NC} Check available space before running large analyses
   Command: df -h

3. ${CYAN}Configure SRA Tools:${NC} Set up SRA tools to use mounted storage for cache
   Reference: deployment/scripts/modules/sra_config.sh

4. ${CYAN}Pipeline Monitoring:${NC} Use the --keep-recent flag during active analysis
   to preserve current work while cleaning old cache

For more information, see the pipeline documentation in README.md

EOF
