# Storage Optimization Guide for seqGet_aws.sh

## 🔍 Investigation Summary

### Root Causes of /dev/root Storage Growth

The original script had several issues that caused temporary files to accumulate on `/dev/root` instead of the intended large storage mount:

1. **Missing TMPDIR Assignment**: Line 44 was missing `export TMPDIR="/pipeline/results/temp"`
2. **Incomplete SRA Configuration**: SRA tools were creating cache files in default locations
3. **Limited Tool Environment Variables**: Many tools weren't configured to use the large storage
4. **Insufficient Cleanup**: Cache cleanup was not comprehensive enough
5. **No Storage Monitoring**: No visibility into storage usage during processing

## 🛠️ Key Improvements Made

### 1. Fixed Storage Configuration
```bash
# Before (BROKEN):
elif [[ -d "/pipeline/results" ]]; then
    # TMPDIR was missing!
    export TMP="/pipeline/results/temp"
    export TEMP="/pipeline/results/temp"

# After (FIXED):
elif [[ -d "/pipeline/results" ]]; then
    export TMPDIR="/pipeline/results/temp"  # ✅ NOW INCLUDED
    export TMP="/pipeline/results/temp"
    export TEMP="/pipeline/results/temp"
```

### 2. Comprehensive Environment Variable Setup
Added support for many more tools:
```bash
export SAMTOOLS_TEMP_DIR="$TMPDIR"
export BCFTOOLS_TEMP_DIR="$TMPDIR"
export JAVA_TMP_DIR="$TMPDIR"
export _JAVA_OPTIONS="-Djava.io.tmpdir=$TMPDIR"
export GZIP_TMPDIR="$TMPDIR"
export SORT_TMPDIR="$TMPDIR"
```

### 3. Aggressive SRA Cache Prevention
```bash
# Enhanced SRA configuration
export SRA_DISABLE_CACHE=1
export SRA_NO_AUTO_DOWNLOAD=1
export NCBI_VDB_QUALITY=R
export VDB_CACHE_SIZE=0
export SRA_CACHEDIR="$TMPDIR/sra"
export NCBI_HOME="$TMPDIR/ncbi"
export VDB_ROOT="$TMPDIR/vdb"

# Symbolic link redirection
ln -sf "$TMPDIR/redirected_caches/ncbi" "$HOME/.ncbi"
```

### 4. Organized Temporary Directory Structure
```bash
mkdir -p "$TMPDIR"/{samtools,sra,parallel,monitor}
```

### 5. Enhanced Cleanup Function
- Removes all temporary cache locations
- Safely handles symbolic links
- Cleans up any remaining /tmp files
- Comprehensive error handling

### 6. Real-time Storage Monitoring
```bash
monitor_storage_usage()  # Shows usage for all storage locations
check_storage_usage()    # Per-location monitoring with warnings
```

## 📊 Storage Monitoring Features

The improved script now provides:

- **Real-time storage monitoring** at script start and end
- **Warning thresholds** (80% and 90% full)
- **Large file detection** in /tmp
- **Per-location breakdown** of storage usage

## 🚀 Usage Recommendations

### 1. Environment Variables for Maximum Control
Set these before running the script:

```bash
# Force large storage usage
export TMPDIR="/mnt/data1/tmp"
export TMP="/mnt/data1/tmp" 
export TEMP="/mnt/data1/tmp"

# Additional tool-specific variables
export SAMTOOLS_TEMP_DIR="/mnt/data1/tmp/samtools"
export SRA_CACHEDIR="/mnt/data1/tmp/sra"

# Run the script
./seqGet_aws.sh your_srr_list.txt
```

### 2. Pre-run Storage Check
```bash
# Check available space before starting
df -h /mnt/data1
df -h /

# Ensure /mnt/data1 has sufficient space (recommend 500GB+ free)
```

### 3. Monitor During Execution
The script now provides real-time storage monitoring. Watch for:
- Warning messages about storage usage
- Large file alerts in /tmp
- Cache redirection confirmations

### 4. Post-run Verification
```bash
# Check that no large files remain in /tmp
find /tmp -size +100M -type f

# Verify cache cleanup worked
ls -la ~/.ncbi ~/ncbi 2>/dev/null || echo "No cache directories found"
```

## 🔧 Advanced Configuration

### Custom Storage Locations
Modify the storage priority in the script:

```bash
# Priority order: /mnt/data1 → /pipeline/results → /tmp
if [[ -d "/your/custom/path" ]]; then
    export TMPDIR="/your/custom/path/tmp"
    # ... rest of configuration
elif [[ -d "/mnt/data1" ]]; then
    # ... existing logic
fi
```

### Memory-Conscious Processing
For systems with limited RAM:

```bash
# Reduce parallel jobs
export PARALLEL_JOBS=2
export THREADS_PER_JOB=1

# Use streaming more aggressively
export SRA_DISABLE_CACHE=1
```

## 🐛 Troubleshooting

### If /dev/root Still Grows:
1. **Check environment inheritance**: Ensure child processes inherit variables
2. **Monitor tool behavior**: Some tools might ignore environment variables
3. **Use strace**: `strace -e trace=openat ./seqGet_aws.sh` to see file access
4. **Check for Java tools**: They often need explicit `-Djava.io.tmpdir`

### Storage Monitoring Commands:
```bash
# Real-time monitoring during processing
watch -n 5 'df -h / /mnt/data1'

# Find processes using large files
lsof +L1

# Check for memory-mapped files
cat /proc/meminfo | grep -i mapped
```

## 📝 Summary

The improved script addresses all major causes of `/dev/root` storage growth by:

1. ✅ **Fixed missing TMPDIR assignment**
2. ✅ **Comprehensive tool environment variable setup**  
3. ✅ **Aggressive SRA cache prevention and redirection**
4. ✅ **Organized temporary directory structure**
5. ✅ **Enhanced cleanup and monitoring**
6. ✅ **Real-time storage usage visibility**

These changes should eliminate unexpected storage growth on `/dev/root` and ensure all temporary files are properly allocated to the large storage mount at `/mnt/data1`.
