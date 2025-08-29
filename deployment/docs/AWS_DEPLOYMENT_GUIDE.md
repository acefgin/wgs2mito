# AWS Deployment Guide for Mitochondrial Pipeline

Complete guide for deploying and running the AWS-optimized mitochondrial sequence extraction pipeline (alignment-free) on Amazon EC2.

## 📋 Table of Contents

- [Overview](#overview)
- [AWS Prerequisites](#aws-prerequisites)
- [EC2 Instance Selection](#ec2-instance-selection)
- [Quick Deployment](#quick-deployment)
- [Manual Deployment](#manual-deployment)
- [Pipeline Configuration](#pipeline-configuration)
- [Running the Pipeline](#running-the-pipeline)
- [Troubleshooting](#troubleshooting)
- [Cost Optimization](#cost-optimization)
- [Performance Monitoring](#performance-monitoring)

## 🌟 Overview

The AWS-optimized mitochondrial pipeline (`seqGet_aws.sh`) is specifically designed for high-performance processing on Amazon EC2 instances. It features:

- **Parallel Processing**: Process multiple SRRs simultaneously using GNU Parallel
- **AWS S3 Integration**: Direct access to SRA data via S3 (faster than traditional NCBI access)
- **Instance Store Optimization**: Automatic detection and use of NVMe storage
- **Resource Auto-detection**: Automatically configures based on EC2 instance type
- **CloudWatch Integration**: Performance monitoring and custom metrics
- **Cost Optimization**: Efficient resource usage and spot instance support

## 🔧 AWS Prerequisites

### Required AWS Resources

1. **AWS Account** with appropriate permissions
2. **EC2 Instance** (see recommendations below)
3. **IAM Role** with required permissions
4. **Security Group** with appropriate network access
5. **Storage** (EBS volumes or instance store)

### IAM Permissions

Create an IAM role with these permissions for your EC2 instance:

```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Effect": "Allow",
            "Action": [
                "cloudwatch:PutMetricData",
                "cloudwatch:GetMetricStatistics",
                "cloudwatch:ListMetrics",
                "ec2:DescribeInstances",
                "ec2:DescribeVolumes",
                "s3:GetObject",
                "s3:ListBucket"
            ],
            "Resource": "*"
        },
        {
            "Effect": "Allow",
            "Action": [
                "s3:GetObject"
            ],
            "Resource": [
                "arn:aws:s3:::sra-pub-run-odp/*",
                "arn:aws:s3:::sra-pub-src-*/*"
            ]
        }
    ]
}
```

### Security Group Configuration

Configure your security group with these rules:

| Type | Protocol | Port Range | Source | Description |
|------|----------|------------|--------|-------------|
| SSH | TCP | 22 | Your IP | SSH access |
| HTTPS | TCP | 443 | 0.0.0.0/0 | SRA data download |
| HTTP | TCP | 80 | 0.0.0.0/0 | Package downloads |

## 🖥️ EC2 Instance Selection

### Recommended Instance Types

| Instance Type | vCPUs | Memory | Network | Use Case | Estimated Cost/hour* |
|---------------|-------|--------|---------|-----------|---------------------|
| **c7i.2xlarge** | 8 | 16 GB | Up to 12.5 Gbps | Small-medium workloads | $0.34 |
| **c7i.4xlarge** | 16 | 32 GB | Up to 12.5 Gbps | **Recommended** | $0.68 |
| **c7i.8xlarge** | 32 | 64 GB | 25 Gbps | Large workloads | $1.36 |
| **r6i.4xlarge** | 16 | 128 GB | Up to 12.5 Gbps | Memory-intensive | $1.01 |
| **c6i.4xlarge** | 16 | 32 GB | Up to 12.5 Gbps | Budget option | $0.61 |

*Prices are approximate and vary by region (us-east-1 on-demand pricing)

### Instance Features to Enable

- ✅ **Enhanced Networking** (SR-IOV)
- ✅ **EBS Optimization**
- ✅ **Instance Store** (if available)
- ✅ **Detailed CloudWatch Monitoring**

### Storage Recommendations

1. **Root Volume**: 100 GB gp3 (3,000 IOPS, 125 MB/s)
2. **Data Volume**: 500+ GB gp3 (10,000 IOPS, 250 MB/s) for results
3. **Instance Store**: Use for temporary files (automatically configured)

## 🚀 Quick Deployment

### Option 1: One-Command Setup

Launch an EC2 instance and run:

```bash
# Download and run the setup script
curl -fsSL https://raw.githubusercontent.com/your-repo/deployment/scripts/utilities/setup_aws_environment.sh | bash
```

### Option 2: Step-by-Step Quick Setup

1. **Launch EC2 Instance**:
   ```bash
   # Using AWS CLI (adjust parameters as needed)
   aws ec2 run-instances \
       --image-id ami-0abcdef1234567890 \
       --instance-type c7i.4xlarge \
       --key-name your-key-pair \
       --security-group-ids sg-12345678 \
       --iam-instance-profile Name=BioinformaticsRole \
       --block-device-mappings '[{
           "DeviceName": "/dev/xvda",
           "Ebs": {
               "VolumeSize": 100,
               "VolumeType": "gp3",
               "Iops": 3000,
               "Throughput": 125
           }
       }]'
   ```

2. **Connect to Instance**:
   ```bash
   ssh -i your-key.pem ec2-user@your-instance-ip
   ```

3. **Run Setup Script**:
   ```bash
   # Download setup script
   wget https://raw.githubusercontent.com/your-repo/deployment/scripts/utilities/setup_aws_environment.sh
   chmod +x setup_aws_environment.sh
   
   # Run setup (takes 5-10 minutes)
   ./setup_aws_environment.sh
   ```

4. **Activate Environment**:
   ```bash
   source ~/.mito_pipeline_env
   cd ~/mitochondrial-pipeline
   ```

## 🔧 Manual Deployment

If you prefer manual setup or need customization:

### Step 1: System Preparation

```bash
# Update system
sudo yum update -y  # Amazon Linux
# OR
sudo apt update && sudo apt upgrade -y  # Ubuntu

# Install essential packages
sudo yum install -y git curl wget htop iotop  # Amazon Linux
# OR
sudo apt install -y git curl wget htop iotop  # Ubuntu
```

### Step 2: Install Bioinformatics Tools

```bash
# Install Miniforge (faster than Anaconda)
curl -L -O https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-Linux-x86_64.sh
bash Miniforge3-Linux-x86_64.sh -b
source ~/miniforge3/etc/profile.d/conda.sh

# Create environment
conda create -n mito_pipeline -y -c bioconda -c conda-forge \
    samtools bcftools bwa minimap2 sra-tools parallel awscli
conda activate mito_pipeline
```

### Step 3: Configure Instance Store (if available)

```bash
# Check for NVMe devices
ls /dev/nvme*n1

# Format and mount (example for /dev/nvme1n1)
sudo mkfs.ext4 /dev/nvme1n1
sudo mkdir -p /mnt/nvme-temp
sudo mount /dev/nvme1n1 /mnt/nvme-temp
sudo chmod 777 /mnt/nvme-temp
```

### Step 4: Network Optimization

```bash
# Optimize network settings
sudo tee -a /etc/sysctl.conf << EOF
net.core.rmem_default = 262144
net.core.rmem_max = 16777216
net.core.wmem_default = 262144
net.core.wmem_max = 16777216
EOF

sudo sysctl -p
```

### Step 5: Download Pipeline Scripts

```bash
# Create pipeline directory
mkdir -p ~/mitochondrial-pipeline
cd ~/mitochondrial-pipeline

# Download AWS-optimized script
wget https://raw.githubusercontent.com/your-repo/seqGet_aws.sh
chmod +x seqGet_aws.sh
```

## ⚙️ Pipeline Configuration

### Environment Variables

The pipeline automatically detects AWS environment, but you can override:

```bash
# Optional overrides in ~/.bashrc
export PARALLEL_JOBS=8          # Number of parallel SRR processes
export THREADS_PER_JOB=4        # Threads per process
export FAST_STORAGE_PATH="/mnt/nvme-temp"  # Fast storage location
export AWS_REGION="us-east-1"   # AWS region for S3 access
```

### Reference Genome Setup

```bash
# Download mouse mitochondrial reference (example)
curl -s "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/efetch.fcgi?db=nuccore&id=NC_005089.1&rettype=fasta" > reference_mt.fasta

# Or for your specific organism
# Replace NC_005089.1 with your reference accession
```

### SRR List Preparation

Create a file with SRR accessions (one per line):

```bash
cat > srr_list.txt << EOF
SRR13735263
SRR13735264
SRR13735265
EOF
```

## 🏃‍♂️ Running the Pipeline

### Basic Usage

```bash
# Activate environment
source ~/.mito_pipeline_env

# Navigate to pipeline directory
cd ~/mitochondrial-pipeline

# Run pipeline
./seqGet_aws.sh srr_list.txt
```

### Advanced Usage

```bash
# Custom parallel configuration
PARALLEL_JOBS=6 THREADS_PER_JOB=6 ./seqGet_aws.sh srr_list.txt

# Use specific storage location
FAST_STORAGE_PATH="/data" ./seqGet_aws.sh srr_list.txt

# Process only aligned SRRs (skip confirmation for non-aligned)
echo "y" | ./seqGet_aws.sh srr_list.txt
```

### Monitoring Progress

The pipeline provides real-time progress monitoring:

```bash
# Monitor in separate terminal
tail -f mito_results/aws_performance.log

# Check job status
parallel --joblog mito_results/logs/aligned_jobs.log --resume-failed

# Monitor system resources
htop
iotop
```

## 🔍 Troubleshooting

### Common Issues

#### 1. No Space Left on Device

```bash
# Check disk usage
df -h

# Clean up temporary files
rm -rf /tmp/sra-cache-*
rm -rf /mnt/nvme-temp/mito_results/temp/*

# Use different storage location
FAST_STORAGE_PATH="/home/ec2-user/temp" ./seqGet_aws.sh srr_list.txt
```

#### 2. SRA Download Failures

```bash
# Check network connectivity
curl -I https://sra-pub-run-odp.s3.amazonaws.com

# Verify AWS region
curl -s http://169.254.169.254/latest/meta-data/placement/region

# Check SRA tools configuration
vdb-config --report
```

#### 3. Memory Issues

```bash
# Reduce parallel jobs
PARALLEL_JOBS=2 ./seqGet_aws.sh srr_list.txt

# Monitor memory usage
free -h
watch 'free -h && echo "---" && ps aux --sort=-%mem | head -10'
```

#### 4. Performance Issues

```bash
# Check instance store mounting
mount | grep nvme

# Verify Enhanced Networking
ethtool -i eth0 | grep driver
lspci | grep -i "virtual function"

# Check CPU utilization
top -1  # Press '1' to see all cores
```

### Log Analysis

```bash
# Check error logs
tail -50 mito_results/aws_processing_errors.log

# Analyze performance metrics
grep "PERF" mito_results/aws_performance.log | tail -20

# Check job completion status
parallel --joblog mito_results/logs/aligned_jobs.log --resume-failed --dry-run
```

### Performance Debugging

```bash
# Network throughput test
iperf3 -c iperf.he.net -t 10

# Disk I/O test
dd if=/dev/zero of=/mnt/nvme-temp/test bs=1M count=1000
dd if=/mnt/nvme-temp/test of=/dev/null bs=1M

# SRA download speed test
time sam-dump --header SRR13735263 | head -1000 > /dev/null
```

## 💰 Cost Optimization

### Spot Instances

Use Spot Instances for significant cost savings (60-70% off):

```bash
# Request spot instance
aws ec2 request-spot-instances \
    --spot-price "0.50" \
    --instance-count 1 \
    --type "one-time" \
    --launch-specification '{
        "ImageId": "ami-0abcdef1234567890",
        "InstanceType": "c7i.4xlarge",
        "KeyName": "your-key-pair",
        "SecurityGroupIds": ["sg-12345678"],
        "IamInstanceProfile": {"Name": "BioinformaticsRole"}
    }'
```

### Auto-Shutdown

Add auto-shutdown to prevent unexpected costs:

```bash
# Add to end of seqGet_aws.sh or run separately
cat >> auto_shutdown.sh << 'EOF'
#!/bin/bash
# Auto-shutdown after pipeline completion
sleep 1800  # Wait 30 minutes for cleanup
echo "Auto-shutting down instance..."
sudo shutdown -h now
EOF

chmod +x auto_shutdown.sh
nohup ./auto_shutdown.sh &
```

### Resource Right-Sizing

Monitor and adjust instance size:

```bash
# Check resource utilization
aws cloudwatch get-metric-statistics \
    --namespace AWS/EC2 \
    --metric-name CPUUtilization \
    --dimensions Name=InstanceId,Value=i-1234567890abcdef0 \
    --start-time 2023-01-01T00:00:00Z \
    --end-time 2023-01-02T00:00:00Z \
    --period 300 \
    --statistics Average
```

## 📊 Performance Monitoring

### CloudWatch Dashboards

Create custom dashboard for monitoring:

```json
{
    "widgets": [
        {
            "type": "metric",
            "properties": {
                "metrics": [
                    ["Bioinformatics/MitoPipeline", "SamplesProcessed"],
                    ["Bioinformatics/MitoPipeline", "SamplesPerHour"],
                    ["AWS/EC2", "CPUUtilization", "InstanceId", "i-1234567890abcdef0"]
                ],
                "period": 300,
                "stat": "Average",
                "region": "us-east-1",
                "title": "Pipeline Performance"
            }
        }
    ]
}
```

### Custom Metrics

The pipeline automatically sends metrics to CloudWatch:

- `SamplesProcessed` - Number of successfully processed samples
- `ProcessingDuration` - Total pipeline duration
- `SamplesPerHour` - Processing throughput

### Real-time Monitoring

```bash
# Monitor progress
watch -n 30 'echo "=== Job Status ===" && \
    parallel --joblog mito_results/logs/aligned_jobs.log --resume-failed --dry-run | head -5 && \
    echo "=== System Resources ===" && \
    free -h && df -h /mnt/nvme-temp'

# Monitor network I/O
iftop -i eth0

# Monitor processes
watch 'ps aux --sort=-%cpu | head -20'
```

### Performance Benchmarking

```bash
# Benchmark script
cat > benchmark.sh << 'EOF'
#!/bin/bash
echo "=== AWS Instance Benchmark ==="
echo "Instance: $(curl -s http://169.254.169.254/latest/meta-data/instance-type)"
echo "Region: $(curl -s http://169.254.169.254/latest/meta-data/placement/region)"
echo "CPU cores: $(nproc)"
echo "Memory: $(free -h | awk '/^Mem:/{print $2}')"

echo -e "\n=== CPU Performance ==="
time (for i in {1..4}; do (yes > /dev/null &); done; sleep 10; pkill yes)

echo -e "\n=== Memory Bandwidth ==="
dd if=/dev/zero of=/dev/null bs=1M count=1000 2>&1 | grep "MB/s"

echo -e "\n=== Disk I/O Performance ==="
dd if=/dev/zero of=/tmp/test bs=1M count=1000 2>&1 | grep "MB/s"
dd if=/tmp/test of=/dev/null bs=1M 2>&1 | grep "MB/s"
rm -f /tmp/test

echo -e "\n=== Network Performance ==="
time curl -s -o /dev/null https://sra-pub-run-odp.s3.amazonaws.com/

echo -e "\n=== SRA Tools Test ==="
time timeout 30 sam-dump --header SRR13735263 | head -100 > /dev/null
EOF

chmod +x benchmark.sh
./benchmark.sh
```

## 📚 Additional Resources

### Documentation Links

- [AWS EC2 Instance Types](https://aws.amazon.com/ec2/instance-types/)
- [Enhanced Networking on Linux](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/enhanced-networking.html)
- [EBS Volume Types](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/ebs-volume-types.html)
- [SRA Toolkit Documentation](https://github.com/ncbi/sra-tools/wiki)
- [GNU Parallel Tutorial](https://www.gnu.org/software/parallel/parallel_tutorial.html)

### Support and Community

- **Issues**: Report bugs and request features via GitHub issues
- **Documentation**: Check the repository wiki for additional guides
- **Performance**: Share benchmarks and optimizations via discussions

### Best Practices Summary

1. **Use compute-optimized instances** (c5, c6, c7 series)
2. **Enable Enhanced Networking** for better throughput
3. **Use instance store** for temporary files when available
4. **Monitor costs** with billing alerts and auto-shutdown
5. **Optimize parallel jobs** based on instance resources
6. **Use Spot Instances** for cost savings on non-critical workloads
7. **Regular monitoring** of performance metrics
8. **Backup important results** to S3 or EBS snapshots

---

This deployment guide should get you started with high-performance mitochondrial genome processing on AWS. For specific use cases or advanced configurations, refer to the performance monitoring and cost optimization guides.
