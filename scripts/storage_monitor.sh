#!/usr/bin/env bash
set -euo pipefail

# storage_monitor.sh - Storage monitoring and cleanup utilities for mt_pipeline
# Usage:
#   bash storage_monitor.sh [command] [options]
#
# Commands:
#   monitor <outdir>           - Monitor storage usage in real-time
#   cleanup <outdir>           - Clean up temporary and intermediate files
#   estimate <srr_list.txt>    - Estimate storage requirements for batch
#   report <outdir>            - Generate storage usage report

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log_info() { echo -e "${BLUE}[INFO]${NC} $*"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }
log_success() { echo -e "${GREEN}[SUCCESS]${NC} $*"; }

# Convert bytes to human readable format
bytes_to_human() {
    local bytes="$1"
    if [[ "$bytes" =~ ^[0-9]+$ ]]; then
        numfmt --to=iec "$bytes" 2>/dev/null || echo "${bytes}B"
    else
        echo "$bytes"
    fi
}

# Monitor storage usage in real-time
monitor_storage() {
    local outdir="${1:?Output directory required}"
    
    if [[ ! -d "$outdir" ]]; then
        log_error "Directory $outdir does not exist"
        return 1
    fi
    
    log_info "Monitoring storage usage in $outdir (press Ctrl+C to stop)"
    echo
    
    while true; do
        clear
        echo "=== MT Pipeline Storage Monitor ==="
        echo "Directory: $outdir"
        echo "Time: $(date)"
        echo
        
        # Overall usage
        local total_size=$(du -sb "$outdir" 2>/dev/null | cut -f1 || echo "0")
        echo "Total Usage: $(bytes_to_human "$total_size")"
        echo
        
        # Breakdown by subdirectory
        echo "Storage Breakdown:"
        echo "=================="
        for subdir in tmp fastq sra_cache bam vcf consensus logs; do
            local dir_path="$outdir/$subdir"
            if [[ -d "$dir_path" ]]; then
                local dir_size=$(du -sb "$dir_path" 2>/dev/null | cut -f1 || echo "0")
                local file_count=$(find "$dir_path" -type f 2>/dev/null | wc -l || echo "0")
                printf "%-12s: %10s (%s files)\n" "$subdir" "$(bytes_to_human "$dir_size")" "$file_count"
            fi
        done
        
        echo
        
        # Disk space information
        echo "Disk Space:"
        echo "==========="
        df -h "$outdir" | tail -1 | awk '{printf "Available: %s / %s (%s used)\n", $4, $2, $5}'
        
        # Check for NVMe temporary storage with filesystem info
        for nvme_path in "/mnt/data" "/mnt" "/tmp"; do
            if [[ -d "$nvme_path" && -w "$nvme_path" ]]; then
                local device_info=$(df "$nvme_path" | tail -1 | awk '{print $1}')
                local fs_type=$(df -T "$nvme_path" | tail -1 | awk '{print $2}')
                if [[ "$device_info" =~ nvme ]] || [[ "$nvme_path" == "/mnt/data" ]]; then
                    echo "NVMe ($nvme_path, $fs_type): $(df -h "$nvme_path" | tail -1 | awk '{printf "%s / %s (%s used)", $4, $2, $5}')"
                    # Performance hint based on filesystem
                    if [[ "$fs_type" == "ext4" ]]; then
                        echo "  💡 Consider XFS for 15-30% better performance with genomics workloads"
                    elif [[ "$fs_type" == "xfs" ]]; then
                        echo "  ✓ Optimized filesystem for high-performance genomics workloads"
                    fi
                    break
                fi
            fi
        done
        
        echo
        
        # Active processes
        echo "Active Processes:"
        echo "================"
        local active_count=$(pgrep -f "mt_pipeline.sh\|fasterq-dump\|minimap2\|samtools" | wc -l || echo "0")
        echo "MT Pipeline processes: $active_count"
        
        # Large temporary files
        echo
        echo "Large Temporary Files (>1GB):"
        echo "============================="
        find "$outdir" -type f -size +1G 2>/dev/null | head -10 | while read -r file; do
            local size=$(stat -c%s "$file" 2>/dev/null || echo "0")
            echo "  $(basename "$file"): $(bytes_to_human "$size")"
        done
        
        sleep 5
    done
}

# Clean up temporary and intermediate files
cleanup_storage() {
    local outdir="${1:?Output directory required}"
    local force="${2:-false}"
    
    if [[ ! -d "$outdir" ]]; then
        log_error "Directory $outdir does not exist"
        return 1
    fi
    
    log_info "Analyzing storage usage in $outdir"
    
    local total_before=$(du -sb "$outdir" 2>/dev/null | cut -f1 || echo "0")
    local cleaned_bytes=0
    
    # Clean up temporary files
    if [[ -d "$outdir/tmp" ]]; then
        log_info "Cleaning temporary files..."
        local tmp_before=$(du -sb "$outdir/tmp" 2>/dev/null | cut -f1 || echo "0")
        
        # Remove fasterq temporary files
        find "$outdir/tmp" -name "fasterq.tmp*" -type f -delete 2>/dev/null || true
        
        # Remove sort temporary files
        find "$outdir/tmp" -name "sort_*" -type f -delete 2>/dev/null || true
        
        # Remove empty directories
        find "$outdir/tmp" -type d -empty -delete 2>/dev/null || true
        
        local tmp_after=$(du -sb "$outdir/tmp" 2>/dev/null | cut -f1 || echo "0")
        local tmp_cleaned=$((tmp_before - tmp_after))
        cleaned_bytes=$((cleaned_bytes + tmp_cleaned))
        
        if [[ $tmp_cleaned -gt 0 ]]; then
            log_success "Cleaned $(bytes_to_human "$tmp_cleaned") from tmp/"
        fi
    fi
    
    # Clean up FASTQ files (if force is enabled)
    if [[ -d "$outdir/fastq" && "$force" == "true" ]]; then
        log_warn "Force cleaning FASTQ files..."
        local fastq_before=$(du -sb "$outdir/fastq" 2>/dev/null | cut -f1 || echo "0")
        rm -rf "$outdir/fastq"/*
        mkdir -p "$outdir/fastq"
        cleaned_bytes=$((cleaned_bytes + fastq_before))
        
        if [[ $fastq_before -gt 0 ]]; then
            log_success "Cleaned $(bytes_to_human "$fastq_before") from fastq/"
        fi
    fi
    
    # Clean up SRA cache
    if [[ -d "$outdir/sra_cache" ]]; then
        log_info "Cleaning SRA cache..."
        local sra_before=$(du -sb "$outdir/sra_cache" 2>/dev/null | cut -f1 || echo "0")
        rm -rf "$outdir/sra_cache"/*
        mkdir -p "$outdir/sra_cache"
        cleaned_bytes=$((cleaned_bytes + sra_before))
        
        if [[ $sra_before -gt 0 ]]; then
            log_success "Cleaned $(bytes_to_human "$sra_before") from sra_cache/"
        fi
    fi
    
    # Clean up NVMe temporary directories
    for nvme_path in "/mnt/data" "/mnt" "/tmp"; do
        if [[ -d "$nvme_path" ]]; then
            local mt_batch_dirs=$(find "$nvme_path" -name "mt_batch_*" -type d 2>/dev/null || true)
            if [[ -n "$mt_batch_dirs" ]]; then
                log_info "Cleaning NVMe temporary directories..."
                echo "$mt_batch_dirs" | while read -r dir; do
                    if [[ -d "$dir" ]]; then
                        local dir_size=$(du -sb "$dir" 2>/dev/null | cut -f1 || echo "0")
                        rm -rf "$dir"
                        cleaned_bytes=$((cleaned_bytes + dir_size))
                        log_success "Cleaned $(bytes_to_human "$dir_size") from $dir"
                    fi
                done
            fi
        fi
    done
    
    local total_after=$(du -sb "$outdir" 2>/dev/null | cut -f1 || echo "0")
    local total_cleaned=$((total_before - total_after))
    
    echo
    log_info "Cleanup Summary:"
    echo "  Before: $(bytes_to_human "$total_before")"
    echo "  After:  $(bytes_to_human "$total_after")"
    echo "  Cleaned: $(bytes_to_human "$total_cleaned")"
}

# Estimate storage requirements for batch processing
estimate_batch_storage() {
    local srr_list="${1:?SRR list file required}"
    
    if [[ ! -f "$srr_list" ]]; then
        log_error "SRR list file $srr_list does not exist"
        return 1
    fi
    
    local total_srrs=$(grep -v '^#' "$srr_list" | grep -v '^[[:space:]]*$' | wc -l)
    
    log_info "Estimating storage requirements for $total_srrs samples"
    echo
    
    # Storage estimates based on typical usage patterns
    local per_sample_estimates=(
        ["Small sample (<1GB SRA)"]="20GB"
        ["Medium sample (1-10GB SRA)"]="75GB"
        ["Large sample (>10GB SRA)"]="150GB"
    )
    
    echo "Per-sample storage estimates (peak usage during processing):"
    echo "==========================================================="
    for category in "Small sample (<1GB SRA)" "Medium sample (1-10GB SRA)" "Large sample (>10GB SRA)"; do
        echo "  $category: ${per_sample_estimates[$category]}"
    done
    echo
    
    # Conservative batch estimates
    local conservative_per_sample=75  # GB
    local optimized_per_sample=25     # GB (with optimizations)
    
    local conservative_total=$((total_srrs * conservative_per_sample))
    local optimized_total=$((total_srrs * optimized_per_sample))
    
    echo "Batch processing estimates:"
    echo "=========================="
    echo "  Conservative (original pipeline): ${conservative_total}GB total"
    echo "  Optimized (with cleanup): ${optimized_total}GB total"
    echo
    
    # Concurrent job recommendations
    echo "Concurrent job recommendations:"
    echo "=============================="
    for storage in 100 200 500 1000; do
        local max_jobs_conservative=$((storage / conservative_per_sample))
        local max_jobs_optimized=$((storage / optimized_per_sample))
        echo "  ${storage}GB available: $max_jobs_conservative jobs (conservative) / $max_jobs_optimized jobs (optimized)"
    done
}

# Generate detailed storage usage report
generate_report() {
    local outdir="${1:?Output directory required}"
    
    if [[ ! -d "$outdir" ]]; then
        log_error "Directory $outdir does not exist"
        return 1
    fi
    
    local report_file="$outdir/storage_report_$(date +%Y%m%d_%H%M%S).txt"
    
    log_info "Generating storage report: $report_file"
    
    {
        echo "=== MT Pipeline Storage Report ==="
        echo "Generated: $(date)"
        echo "Directory: $outdir"
        echo
        
        echo "=== Overall Usage ==="
        du -h "$outdir" | tail -1
        echo
        
        echo "=== Directory Breakdown ==="
        for subdir in tmp fastq sra_cache bam vcf consensus logs; do
            local dir_path="$outdir/$subdir"
            if [[ -d "$dir_path" ]]; then
                echo "$subdir/:"
                du -sh "$dir_path"/* 2>/dev/null | sort -hr | head -10 || echo "  (empty)"
                echo
            fi
        done
        
        echo "=== Disk Space ==="
        df -h "$outdir"
        echo
        
        echo "=== Large Files (>100MB) ==="
        find "$outdir" -type f -size +100M -exec ls -lh {} \; 2>/dev/null | \
            awk '{print $5, $9}' | sort -hr | head -20
        echo
        
        echo "=== File Counts by Type ==="
        for ext in bam vcf fastq sra log; do
            local count=$(find "$outdir" -name "*.$ext*" -type f 2>/dev/null | wc -l)
            echo "  .$ext files: $count"
        done
        
    } > "$report_file"
    
    log_success "Report generated: $report_file"
}

# Main command dispatcher
case "${1:-help}" in
    monitor)
        monitor_storage "${2:-}"
        ;;
    cleanup)
        cleanup_storage "${2:-}" "${3:-false}"
        ;;
    estimate)
        estimate_batch_storage "${2:-}"
        ;;
    report)
        generate_report "${2:-}"
        ;;
    help|*)
        echo "MT Pipeline Storage Monitor"
        echo
        echo "Usage: $0 <command> [options]"
        echo
        echo "Commands:"
        echo "  monitor <outdir>           Monitor storage usage in real-time"
        echo "  cleanup <outdir> [force]   Clean up temporary files (force=true removes FASTQ)"
        echo "  estimate <srr_list.txt>    Estimate storage requirements for batch"
        echo "  report <outdir>            Generate detailed storage usage report"
        echo
        echo "Examples:"
        echo "  $0 monitor /path/to/results"
        echo "  $0 cleanup /path/to/results"
        echo "  $0 cleanup /path/to/results true  # Force cleanup including FASTQ"
        echo "  $0 estimate samples.txt"
        echo "  $0 report /path/to/results"
        ;;
esac
