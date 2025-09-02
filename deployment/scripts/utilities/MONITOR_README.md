# File Size Monitoring Scripts

This directory contains scripts for monitoring file size changes in the `/mnt/data/results/` directory, which is essential for tracking the progress of data processing pipelines.

## Scripts Overview

### 1. `monitor_file_sizes.sh` - Main Monitoring Script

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

### 2. `quick_monitor.sh` - Wrapper Script

A simple wrapper that provides easy access to common monitoring scenarios.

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

## Output Examples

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

These scripts can be integrated into your data processing pipeline:

1. **Start monitoring** before beginning processing
2. **Track progress** during execution  
3. **Detect issues** through unexpected size changes
4. **Generate reports** after completion

Example integration:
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
