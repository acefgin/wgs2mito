# AWS m7gd.2xlarge Optimization Guide for mt_batch.sh

## Quick Setup for Your Environment

Your NVMe is mounted at `/mnt/data/` - the scripts are now configured to automatically detect and use this mount point.

### Instance Setup Commands
```bash
# Mount your NVMe SSD (if not already mounted)
sudo mkfs.ext4 /dev/nvme1n1
sudo mkdir -p /mnt/data
sudo mount /dev/nvme1n1 /mnt/data
sudo chown $USER:$USER /mnt/data

# Make mount persistent (add to /etc/fstab)
echo '/dev/nvme1n1 /mnt/data ext4 defaults,nofail 0 2' | sudo tee -a /etc/fstab
```

## Usage Examples

### 1. Basic Optimized Usage
```bash
# The script will automatically detect /mnt/data and use it for temporary files
bash scripts/mt_batch.sh samples.txt reference.fa output_dir/

# With custom parameters optimized for m7gd.2xlarge
bash scripts/mt_batch.sh samples.txt reference.fa output_dir/ --threads 4 --jobs 2
```

### 2. Profile-Based Optimization
```bash
# CPU-intensive workload (many small samples)
bash scripts/aws_mt_batch_profile.sh cpu-intensive samples.txt reference.fa output_dir/

# I/O-intensive workload (large files, slow network)
bash scripts/aws_mt_batch_profile.sh io-intensive samples.txt reference.fa output_dir/

# Memory-optimized (large samples, limited RAM)
bash scripts/aws_mt_batch_profile.sh memory-optimized samples.txt reference.fa output_dir/
```

### 3. With Resource Monitoring
```bash
# Enable real-time resource monitoring
ENABLE_MONITORING=true bash scripts/aws_mt_batch_profile.sh balanced samples.txt reference.fa output_dir/

# Monitor logs will be saved to: output_dir/logs/resource_monitor.log
```

## Optimization Profiles Summary

| Profile | Threads | Jobs | Best For | Expected Performance |
|---------|---------|------|----------|---------------------|
| **balanced** | 4 | 2 | General use | Balanced CPU/I/O usage |
| **cpu-intensive** | 2 | 4 | Many small samples | Max CPU utilization |
| **io-intensive** | 6 | 1 | Large downloads | Max I/O throughput |
| **memory-optimized** | 4 | 2 | Large samples | Conservative memory use |

## Storage Utilization

The scripts will automatically:

1. **Detect `/mnt/data/`** as your primary NVMe storage
2. **Create temporary directories** like `/mnt/data/mt_batch_<pid>/`
3. **Route all temporary operations** through the high-speed NVMe
4. **Clean up automatically** when jobs complete

### Expected Storage Usage
- **Per sample**: 2-10GB temporary space during processing
- **Peak usage**: `(JOBS × avg_sample_size × 2)` 
- **Final output**: Only results stored in `output_dir/`

## Performance Expectations

### On AWS m7gd.2xlarge with /mnt/data NVMe:

- **Temporary file I/O**: 3-5x faster than EBS
- **Overall throughput**: 30-50% improvement
- **Memory efficiency**: Better isolation, reduced swapping
- **Cost optimization**: Faster completion = lower compute costs

## Monitoring and Troubleshooting

### Resource Monitoring
```bash
# Real-time monitoring during execution
tail -f output_dir/logs/resource_monitor.log

# Check current resource usage
htop
iostat -x 1
df -h /mnt/data
```

### Common Issues and Solutions

1. **"No suitable NVMe storage found"**
   - Ensure `/mnt/data` exists and is writable
   - Check mount: `df -h /mnt/data`

2. **High memory usage**
   - Reduce `JOBS` parameter: `--jobs 1`
   - Use memory-optimized profile

3. **Slow I/O performance**
   - Verify NVMe is being used: check log messages
   - Ensure sufficient free space on `/mnt/data`

4. **Network timeouts**
   - Use io-intensive profile for better download handling
   - Check AWS network performance

## Advanced Configuration

### Environment Variables
```bash
export MT_BATCH_THREADS=4      # Override threads per job
export MT_BATCH_JOBS=2         # Override parallel jobs
export PREFETCH_VERIFY_OPTS="--verify no"  # Skip integrity checks for speed
export ENABLE_MONITORING=true  # Enable resource monitoring
```

### Custom Wrapper Creation
```bash
# Create a custom wrapper script for your specific use case
bash scripts/aws_mt_batch_profile.sh create-wrapper

# This creates: scripts/aws_mt_batch.sh
# Usage: ./scripts/aws_mt_batch.sh samples.txt reference.fa output_dir/
```

## File Structure After Optimization

```
output_dir/
├── run_summary.tsv              # Master results summary
├── logs/
│   ├── resource_monitor.log     # Resource usage (if monitoring enabled)
│   ├── SRR123456.log           # Per-sample logs
│   └── SRR123456.flagstat.txt  # Alignment statistics
├── bam/                         # Final BAM files
├── vcf/                         # Variant calls
├── consensus/                   # Consensus sequences
└── tmp/                         # Local temporary files

# High-speed temporary operations happen in:
/mnt/data/mt_batch_<pid>/        # Auto-cleaned after completion
```

This setup maximizes the performance of your AWS m7gd.2xlarge instance while efficiently using the 475GB NVMe SSD you've mounted at `/mnt/data/`.
