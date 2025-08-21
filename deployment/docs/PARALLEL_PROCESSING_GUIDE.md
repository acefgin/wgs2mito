# Parallel Processing Guide for Mitochondrial Pipeline

This guide explains how to use parallel processing capabilities within a single Docker container for the mitochondrial sequence extraction pipeline.

## 🚀 Overview

The pipeline now supports parallel processing of multiple SRR accessions within a single Docker container using GNU parallel. This significantly improves processing speed for large datasets.

## ⚙️ Configuration

### Environment Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `PARALLEL_JOBS` | `$(nproc)` | Number of parallel SRR processes |
| `THREADS_PER_JOB` | `2` | Threads per individual process |
| `ENABLE_PARALLEL` | `true` | Enable/disable parallel processing |

### Resource Allocation

The pipeline automatically detects available resources and suggests optimal settings:

```bash
# Auto-detection (recommended)
PARALLEL_JOBS=$(nproc) THREADS_PER_JOB=2 ./seqGet_aws.sh srr_list.txt

# Manual configuration
PARALLEL_JOBS=4 THREADS_PER_JOB=2 ./seqGet_aws.sh srr_list.txt
```

## 🐳 Docker Container Usage

### Basic Parallel Processing

```bash
# Build the container
cd deployment/docker
docker build -t mito-pipeline-aws .

# Run with parallel processing
docker run --rm \
  -v $(pwd)/data:/data:ro \
  -v $(pwd)/results:/pipeline/results:rw \
  -e PARALLEL_JOBS=4 \
  -e THREADS_PER_JOB=2 \
  mito-pipeline-aws process /data/srr_list.txt
```

### Resource-Optimized Configuration

```bash
# For high-performance systems
docker run --rm \
  --cpus=8 \
  --memory=16g \
  -v $(pwd)/data:/data:ro \
  -v $(pwd)/results:/pipeline/results:rw \
  -e PARALLEL_JOBS=4 \
  -e THREADS_PER_JOB=2 \
  mito-pipeline-aws process /data/srr_list.txt
```

### Docker Compose with Parallel Processing

```yaml
# docker-compose.yml
services:
  mito-pipeline:
    image: mito-pipeline-aws:latest
    environment:
      - PARALLEL_JOBS=4
      - THREADS_PER_JOB=2
      - ENABLE_PARALLEL=true
    volumes:
      - ./data:/data:ro
      - ./results:/pipeline/results:rw
    deploy:
      resources:
        limits:
          cpus: '8.0'
          memory: 16G
```

## 📊 Performance Optimization

### Recommended Configurations

| System Type | Cores | Memory | PARALLEL_JOBS | THREADS_PER_JOB | Total Threads |
|-------------|-------|--------|---------------|-----------------|---------------|
| Small | 2-4 | 4-8GB | 2 | 2 | 4 |
| Medium | 4-8 | 8-16GB | 4 | 2 | 8 |
| Large | 8-16 | 16-32GB | 8 | 2 | 16 |
| High-Performance | 16+ | 32GB+ | 8-16 | 2-4 | 16-64 |

### Performance Monitoring

The pipeline includes built-in monitoring:

```bash
# Enable detailed progress monitoring
docker run --rm \
  -e PARALLEL_JOBS=4 \
  -e THREADS_PER_JOB=2 \
  -e ENABLE_MONITORING=true \
  mito-pipeline-aws process /data/srr_list.txt
```

## 🔧 Advanced Configuration

### Custom Parallel Settings

```bash
# Maximum parallelization (one job per core)
PARALLEL_JOBS=$(nproc) THREADS_PER_JOB=1 ./seqGet_aws.sh srr_list.txt

# Conservative settings for shared systems
PARALLEL_JOBS=2 THREADS_PER_JOB=2 ./seqGet_aws.sh srr_list.txt

# Memory-intensive processing
PARALLEL_JOBS=2 THREADS_PER_JOB=4 ./seqGet_aws.sh srr_list.txt
```

### Disable Parallel Processing

```bash
# Fallback to sequential processing
ENABLE_PARALLEL=false ./seqGet_aws.sh srr_list.txt
```

## 🧪 Testing Parallel Processing

### Run the Test Script

```bash
# Test parallel processing capabilities
cd deployment/scripts
./test_parallel.sh
```

The test script will:
- Check system resources
- Test different parallel configurations
- Provide performance benchmarks
- Give recommendations for your system

### Manual Testing

```bash
# Test with a small dataset
echo "SRR12345678" > test_srr.txt
PARALLEL_JOBS=2 THREADS_PER_JOB=2 ./seqGet_aws.sh test_srr.txt
```

## 📈 Performance Benchmarks

### Expected Speedup

| Configuration | Sequential Time | Parallel Time | Speedup |
|---------------|----------------|---------------|---------|
| 2 jobs, 2 threads | 100% | 60% | 1.7x |
| 4 jobs, 2 threads | 100% | 35% | 2.9x |
| 8 jobs, 2 threads | 100% | 25% | 4.0x |

*Results may vary based on system resources and data characteristics*

## 🛠️ Troubleshooting

### Common Issues

1. **Out of Memory Errors**
   ```bash
   # Reduce parallel jobs
   PARALLEL_JOBS=2 THREADS_PER_JOB=1 ./seqGet_aws.sh srr_list.txt
   ```

2. **Slow Performance**
   ```bash
   # Check system resources
   docker stats
   
   # Increase parallel jobs if resources available
   PARALLEL_JOBS=8 THREADS_PER_JOB=2 ./seqGet_aws.sh srr_list.txt
   ```

3. **GNU Parallel Not Found**
   ```bash
   # Fallback to sequential processing
   ENABLE_PARALLEL=false ./seqGet_aws.sh srr_list.txt
   ```

### Debug Mode

```bash
# Enable verbose output
docker run --rm \
  -e PARALLEL_JOBS=2 \
  -e THREADS_PER_JOB=2 \
  -e DEBUG=true \
  mito-pipeline-aws process /data/srr_list.txt
```

## 🔄 AWS Integration

### ECS Task Definition

```json
{
  "family": "mito-pipeline-parallel",
  "cpu": "4096",
  "memory": "8192",
  "environment": [
    {
      "name": "PARALLEL_JOBS",
      "value": "4"
    },
    {
      "name": "THREADS_PER_JOB",
      "value": "2"
    }
  ]
}
```

### AWS Batch Configuration

```bash
# Submit batch job with parallel processing
aws batch submit-job \
  --job-name mito-pipeline-parallel \
  --job-queue mito-pipeline-queue \
  --job-definition mito-pipeline-batch-job \
  --parameters '{"PARALLEL_JOBS":"4","THREADS_PER_JOB":"2"}'
```

## 📋 Best Practices

1. **Start Conservative**: Begin with `PARALLEL_JOBS=2` and increase gradually
2. **Monitor Resources**: Watch CPU and memory usage during processing
3. **Balance Threads**: Keep `PARALLEL_JOBS × THREADS_PER_JOB ≤ available_cores`
4. **Test First**: Always test with a small dataset before large-scale processing
5. **Use Fast Storage**: Mount fast storage for temporary files when possible

## 🎯 Summary

Parallel processing within Docker containers provides significant performance improvements:

- **2-4x speedup** for typical workloads
- **Automatic resource detection** and optimization
- **Fallback to sequential** processing if needed
- **Comprehensive monitoring** and error handling
- **AWS integration** for cloud-scale processing

Use the test script to find optimal settings for your specific environment and data characteristics.
