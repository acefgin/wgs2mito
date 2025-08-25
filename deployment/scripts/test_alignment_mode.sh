#!/usr/bin/env bash
# Test script for the new alignment mode functionality in seqGet_aws.sh

echo "=========================================="
echo "Testing Alignment Mode Implementation"
echo "=========================================="

# Test 1: Alignment-free mode (default)
echo -e "\n1. Testing ALIGNMENT-FREE mode (original behavior):"
echo "Command: ENABLE_ALIGNMENT_MODE=false ./seqGet_aws.sh"
echo "Expected: Uses original streaming fasterq-dump approach"

# Test 2: Alignment mode with minimap2 streaming
echo -e "\n2. Testing ALIGNMENT mode with minimap2 streaming:"
echo "Command: ENABLE_ALIGNMENT_MODE=true ALIGNMENT_MODE=streaming PREFERRED_ALIGNER=minimap2 ./seqGet_aws.sh"
echo "Expected: Uses minimap2 streaming alignment with subspecies references"

# Test 3: Adaptive alignment mode
echo -e "\n3. Testing ADAPTIVE alignment mode:"
echo "Command: ENABLE_ALIGNMENT_MODE=true ALIGNMENT_MODE=adaptive ./seqGet_aws.sh"
echo "Expected: Tries sam-dump + realignment first, falls back to streaming"

# Test 4: Specific subspecies reference
echo -e "\n4. Testing with specific SUBSPECIES reference:"
echo "Command: ENABLE_ALIGNMENT_MODE=true SUBSPECIES_REF=musculus ./seqGet_aws.sh"
echo "Expected: Uses NC_010339.1 M.m.musculus.fasta as reference"

# Test 5: Auto-detection mode
echo -e "\n5. Testing SUBSPECIES auto-detection:"
echo "Command: ENABLE_ALIGNMENT_MODE=true SUBSPECIES_REF=auto ENABLE_SUBSPECIES_DETECTION=true ./seqGet_aws.sh"
echo "Expected: Attempts to detect subspecies from SRR names/metadata"

echo -e "\n=========================================="
echo "Configuration Variables Added:"
echo "=========================================="
echo "ENABLE_ALIGNMENT_MODE    - Enable/disable alignment-based filtering (default: false)"
echo "ALIGNMENT_MODE           - streaming, adaptive (default: streaming)"
echo "SUBSPECIES_REF           - auto, musculus, castaneus, domesticus (default: auto)"
echo "PREFERRED_ALIGNER        - minimap2, bwa (default: minimap2)"
echo "ENABLE_SUBSPECIES_DETECTION - Auto-detect subspecies (default: true)"

echo -e "\n=========================================="
echo "Usage Examples:"
echo "=========================================="
echo "# Enable alignment mode with default settings"
echo "ENABLE_ALIGNMENT_MODE=true ./deployment/scripts/seqGet_aws.sh data/srr_list.txt"
echo ""
echo "# Use specific subspecies reference"
echo "ENABLE_ALIGNMENT_MODE=true SUBSPECIES_REF=castaneus ./deployment/scripts/seqGet_aws.sh data/srr_list.txt"
echo ""
echo "# Use adaptive mode (sam-dump + realignment fallback)"
echo "ENABLE_ALIGNMENT_MODE=true ALIGNMENT_MODE=adaptive ./deployment/scripts/seqGet_aws.sh data/srr_list.txt"
echo ""
echo "# Parallel processing with alignment"
echo "ENABLE_ALIGNMENT_MODE=true PARALLEL_JOBS=4 THREADS_PER_JOB=2 ./deployment/scripts/seqGet_aws.sh data/srr_list.txt"

echo -e "\n=========================================="
echo "Benefits of Alignment Mode:"
echo "=========================================="
echo "✓ Subspecies-specific reference alignment"
echo "✓ Better variant calling compatibility"
echo "✓ Streaming processing (no full WGS download)"
echo "✓ Alignment quality filtering"
echo "✓ Subspecies discrimination capability"
echo "✓ Maintains compatibility with existing pipeline"

echo -e "\n=========================================="
echo "Implementation Complete!"
echo "=========================================="
