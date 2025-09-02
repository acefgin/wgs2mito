# Pipeline Monitoring Scripts

This directory contains scripts for monitoring pipeline execution, including file size changes in the `/mnt/data/results/` directory and real-time process monitoring with unified parallel processing support.

## Scripts Overview

### 1. `monitor_container.sh` - Enhanced Pipeline Process Monitor (NEW)

A comprehensive real-time monitoring script that tracks pipeline execution with unified parallel processing support.

#### Features
- **Unified Parallel Processing Detection**: Automatically detects when both sam-dump and fasterq-dump jobs run simultaneously
- **Job Type Breakdown**: Separate tracking of aligned vs non-aligned job processing
- **Real-time Process Monitoring**: Live updates of active processes by type
- **Enhanced JSON Metrics**: Detailed API endpoints with processing mode information
- **Color-coded Status Display**: Visual indicators for different processing modes
- **Resource Utilization Tracking**: Monitor parallel job coordination and efficiency

#### Usage
```bash
# Interactive monitoring dashboard (recommended)
./monitor_container.sh

# Start monitoring with real-time unified processing detection
./monitor_container.sh display

# JSON API server for external monitoring tools
./monitor_container.sh api 8080

# Get current comprehensive status
./monitor_container.sh stats
```

#### Processing Modes Detected
- **Unified Parallel**: Both sam-dump and fasterq-dump jobs running simultaneously (🚀 indicator)
- **Aligned Jobs**: Only sam-dump processes active (cyan indicators)
- **Non-aligned Jobs**: Only fasterq-dump processes active (yellow indicators)
- **Sequential**: Traditional phase-based processing

#### Sample Output
```
12:34:56 - Mode: Unified Parallel | ✓ 15 | ✗ 2 | ⟳ 8 | Files: 15
  Aligned: ✓ 8, ✗ 1 | Non-aligned: ✓ 7, ✗ 1
  Active jobs: sam-dump: 4 fasterq-dump: 4 
  🚀 UNIFIED PARALLEL PROCESSING ACTIVE - Maximum resource utilization
```

### 2. `monitor_file_sizes.sh` - File Size Monitoring Script

A comprehensive script that monitors directory sizes and tracks changes over time.

#### Features
- **Real-time monitoring** with configurable intervals
- **Change detection** with customizable thresholds
- **Multiple output formats**: table, JSON, CSV
- **Logging** with timestamps
- **Summary statistics**
- **Color-coded output** for easy visualization
- **Baseline establishment** on first run

#### Usage
```bash
# Basic usage
./monitor_file_sizes.sh

# Continuous monitoring every 60 seconds
./monitor_file_sizes.sh -c -i 60

# JSON output with summary
./monitor_file_sizes.sh -o json -s

# Only show changes >= 10MB
./monitor_file_sizes.sh -t 10485760

# Show help
./monitor_file_sizes.sh --help
```

#### Options
- `-i, --interval SECONDS`: Monitoring interval (default: 30)
- `-l, --log-file FILE`: Custom log file path
- `-t, --threshold BYTES`: Minimum change threshold (default: 1024)
- `-o, --output FORMAT`: Output format (table|json|csv)
- `-c, --continuous`: Run continuously
- `-s, --summary`: Show summary statistics
- `-h, --help`: Show help message

### 3. `quick_monitor.sh` - File Size Monitor Wrapper

A simple wrapper that provides easy access to common file size monitoring scenarios.

#### Usage
```bash
# Show usage options
./quick_monitor.sh

# Quick size check with summary
./quick_monitor.sh check

# Start continuous monitoring (30s intervals)
./quick_monitor.sh watch

# Fast monitoring (10s intervals)
./quick_monitor.sh watch-fast

# Slow monitoring (2min intervals)
./quick_monitor.sh watch-slow

# JSON output
./quick_monitor.sh json

# CSV output
./quick_monitor.sh csv

# Only large changes (>=10MB)
./quick_monitor.sh large-only

# Show detailed help
./quick_monitor.sh help
```

## Enhanced JSON API for Unified Processing

The `monitor_container.sh` script provides a comprehensive JSON API that includes unified parallel processing information:

### Enhanced JSON Format
```json
{
  "timestamp": "2025-01-16 12:34:56",
  "processing_mode": {
    "unified_parallel": true,
    "simultaneous_job_types": 2,
    "current_mode": "Unified Parallel"
  },
  "processes": {
    "total_pipeline": 12,
    "sam_dump_jobs": 4,
    "fasterq_dump_jobs": 4,
    "parallel_coordinators": 2,
    "alignment_tools": 2
  },
  "job_statistics": {
    "total_completed": 15,
    "total_failed": 2,
    "aligned_completed": 8,
    "aligned_failed": 1,
    "nonaligned_completed": 7,
    "nonaligned_failed": 1
  },
  "output_files": {
    "mito_sequences": 15,
    "bam_files": 15
  }
}
```

### API Endpoints
```bash
# Start API server on port 8080
./monitor_container.sh api 8080

# Query from external tools
curl http://localhost:8080/

# Get current stats
./monitor_container.sh stats
```

## File Size Monitoring Output Examples

### Table Format (Default)
```
=== File Size Monitor Report - 2025-09-02 12:01:36 ===
Directory                                          Previous     Current      Change         
-------------------------------------------------- ------------ ------------ ---------------
sra_cache                                          50.36G       50.41G       +50.36M        
temp                                               1.83M        1.87M        +40.96K        
```

### JSON Format
```json
{
  "timestamp": "2025-09-02 12:01:36",
  "target_directory": "/mnt/data/results",
  "changes": [
    {
      "path": "/mnt/data/results/sra_cache",
      "previous_size_bytes": 54102016000,
      "current_size_bytes": 54154792960,
      "change_bytes": 52776960,
      "previous_size_human": "50.36G",
      "current_size_human": "50.41G",
      "change_human": "50.36M"
    }
  ]
}
```

### CSV Format
```csv
timestamp,path,previous_size_bytes,current_size_bytes,change_bytes,previous_size_human,current_size_human,change_human
2025-09-02 12:01:36,"/mnt/data/results/sra_cache",54102016000,54154792960,52776960,"50.36G","50.41G","50.36M"
```

## Log Files

- Logs are automatically created in `/tmp/file_monitor/`
- Log filename format: `size_monitor_YYYYMMDD_HHMMSS.log`
- Contains timestamped monitoring events and detected changes
- Custom log file path can be specified with `-l` option

## Color Coding

- **Green**: Size increases
- **Red**: Size decreases  
- **Blue**: Headers and informational text
- **Yellow**: Warnings and status messages
- **Purple**: Summary statistics

## Use Cases

### 1. Pipeline Progress Monitoring
```bash
# Monitor during data processing
./quick_monitor.sh watch
```

### 2. Automated Monitoring
```bash
# JSON output for scripts/automation
./quick_monitor.sh json > pipeline_status.json
```

### 3. Large File Detection
```bash
# Only alert on significant changes
./monitor_file_sizes.sh -t 104857600 -c  # 100MB threshold
```

### 4. Performance Analysis
```bash
# CSV output for analysis
./monitor_file_sizes.sh -o csv -c -i 10 > size_tracking.csv
```

## Requirements

- `sudo` access (for accessing `/mnt/data/results/`)
- `du` command (for directory size calculation)
- `bc` command (for floating-point calculations)
- Bash shell

## Troubleshooting

### Permission Issues
If you get permission errors, ensure:
- The target directory `/mnt/data/results/` exists
- You have sudo privileges
- The scripts are executable (`chmod +x *.sh`)

### Missing Tools
If you get "command not found" errors:
```bash
# Install missing tools (Ubuntu/Debian)
sudo apt-get install bc coreutils

# Install missing tools (CentOS/RHEL)
sudo yum install bc coreutils
```

### Large Output
For directories with many subdirectories, consider:
- Using higher thresholds (`-t` option)
- Filtering output with `grep`
- Using JSON/CSV format for processing

## Integration with Pipeline

These monitoring scripts can be integrated into your data processing pipeline for comprehensive monitoring:

### Unified Processing Pipeline Integration

1. **Start process monitoring** before beginning processing
2. **Track unified parallel execution** in real-time
3. **Monitor resource utilization** and job type distribution
4. **Detect processing mode changes** automatically
5. **Generate comprehensive reports** after completion

#### Example: Complete Pipeline Monitoring
```bash
# Start enhanced pipeline monitoring in background
./monitor_container.sh display > pipeline_monitor.log 2>&1 &
PIPELINE_MONITOR_PID=$!

# Start file size monitoring in background  
./quick_monitor.sh watch > size_monitor.log 2>&1 &
SIZE_MONITOR_PID=$!

# Run your pipeline with unified processing
ENABLE_UNIFIED_PARALLEL=true ./seqGet_aws.sh accessions.txt

# Stop monitoring
kill $PIPELINE_MONITOR_PID $SIZE_MONITOR_PID

# Generate final comprehensive report
./monitor_container.sh stats > final_pipeline_stats.json
./quick_monitor.sh json > final_sizes.json
```

#### Example: API-based Monitoring
```bash
# Start API server for external monitoring
./monitor_container.sh api 8080 &
API_PID=$!

# External monitoring script can query:
while true; do
    curl -s http://localhost:8080/ | jq '.processing_mode.unified_parallel'
    sleep 30
done

# Cleanup
kill $API_PID
```

### Traditional File Size Monitoring Integration

For file size monitoring only:

```bash
# Start monitoring in background
./quick_monitor.sh watch > monitoring.log 2>&1 &
MONITOR_PID=$!

# Run your pipeline
./your_pipeline_script.sh

# Stop monitoring
kill $MONITOR_PID

# Generate final report
./quick_monitor.sh json > final_sizes.json
```
