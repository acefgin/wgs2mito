# AWS Performance Monitoring Guide

Comprehensive guide for monitoring and optimizing the performance of your mitochondrial pipeline on AWS EC2.

## 📊 Table of Contents

- [Overview](#overview)
- [CloudWatch Integration](#cloudwatch-integration)
- [Real-time Monitoring](#real-time-monitoring)
- [Performance Metrics](#performance-metrics)
- [Alerting and Notifications](#alerting-and-notifications)
- [Performance Analysis](#performance-analysis)
- [Benchmarking](#benchmarking)
- [Optimization Strategies](#optimization-strategies)
- [Troubleshooting Performance Issues](#troubleshooting-performance-issues)

## 🌟 Overview

The AWS-optimized mitochondrial pipeline includes comprehensive monitoring capabilities to help you:

- **Track Processing Performance**: Monitor samples per hour, completion rates, and bottlenecks
- **Optimize Resource Usage**: Ensure efficient CPU, memory, and I/O utilization
- **Identify Issues Early**: Detect problems before they impact your analysis
- **Cost Control**: Monitor resource usage to optimize costs
- **Performance Tuning**: Make data-driven decisions for optimization

## ☁️ CloudWatch Integration

### Automatic Metrics Collection

The pipeline automatically sends custom metrics to CloudWatch:

```bash
# Custom metrics sent by seqGet_aws.sh
- Bioinformatics/MitoPipeline/SamplesProcessed    # Count of completed samples
- Bioinformatics/MitoPipeline/ProcessingDuration  # Total pipeline duration (seconds)
- Bioinformatics/MitoPipeline/SamplesPerHour     # Processing throughput
- Bioinformatics/MitoPipeline/FailureRate        # Percentage of failed samples
```

### CloudWatch Agent Setup

If not automatically installed, manually configure CloudWatch agent:

```bash
# Download and install CloudWatch agent
wget https://amazoncloudwatch-agent.s3.amazonaws.com/amazon_linux/amd64/latest/amazon-cloudwatch-agent.rpm
sudo rpm -U amazon-cloudwatch-agent.rpm

# Create configuration
cat > /opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json << 'EOF'
{
    "metrics": {
        "namespace": "Bioinformatics/EC2",
        "metrics_collected": {
            "cpu": {
                "measurement": [
                    "cpu_usage_idle",
                    "cpu_usage_iowait", 
                    "cpu_usage_user",
                    "cpu_usage_system"
                ],
                "metrics_collection_interval": 60,
                "totalcpu": true
            },
            "disk": {
                "measurement": ["used_percent"],
                "metrics_collection_interval": 60,
                "resources": ["*"]
            },
            "diskio": {
                "measurement": [
                    "io_time",
                    "read_bytes",
                    "write_bytes",
                    "reads",
                    "writes"
                ],
                "metrics_collection_interval": 60,
                "resources": ["*"]
            },
            "mem": {
                "measurement": ["mem_used_percent"],
                "metrics_collection_interval": 60
            },
            "netstat": {
                "measurement": [
                    "tcp_established",
                    "tcp_time_wait"
                ],
                "metrics_collection_interval": 60
            },
            "processes": {
                "measurement": [
                    "running",
                    "sleeping",
                    "dead"
                ],
                "metrics_collection_interval": 60
            }
        }
    },
    "logs": {
        "logs_collected": {
            "files": {
                "collect_list": [
                    {
                        "file_path": "/mnt/nvme-temp/mito_results/aws_performance.log",
                        "log_group_name": "BioinformaticsPipeline",
                        "log_stream_name": "{instance_id}/performance"
                    },
                    {
                        "file_path": "/mnt/nvme-temp/mito_results/aws_processing_errors.log",
                        "log_group_name": "BioinformaticsPipeline", 
                        "log_stream_name": "{instance_id}/errors"
                    }
                ]
            }
        }
    }
}
EOF

# Start CloudWatch agent
sudo /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
    -a fetch-config -m ec2 -c file:/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json -s
```

### CloudWatch Dashboard

Create a comprehensive dashboard:

```json
{
    "widgets": [
        {
            "type": "metric",
            "x": 0,
            "y": 0,
            "width": 12,
            "height": 6,
            "properties": {
                "metrics": [
                    [ "Bioinformatics/MitoPipeline", "SamplesProcessed" ],
                    [ ".", "SamplesPerHour" ]
                ],
                "view": "timeSeries",
                "stacked": false,
                "region": "us-east-1",
                "title": "Pipeline Throughput",
                "period": 300
            }
        },
        {
            "type": "metric",
            "x": 12,
            "y": 0,
            "width": 12,
            "height": 6,
            "properties": {
                "metrics": [
                    [ "AWS/EC2", "CPUUtilization", "InstanceId", "i-1234567890abcdef0" ],
                    [ "Bioinformatics/EC2", "cpu_usage_user", "InstanceId", "i-1234567890abcdef0" ],
                    [ ".", "cpu_usage_system", ".", "." ],
                    [ ".", "cpu_usage_iowait", ".", "." ]
                ],
                "view": "timeSeries",
                "stacked": false,
                "region": "us-east-1",
                "title": "CPU Utilization",
                "period": 300
            }
        },
        {
            "type": "metric",
            "x": 0,
            "y": 6,
            "width": 12,
            "height": 6,
            "properties": {
                "metrics": [
                    [ "Bioinformatics/EC2", "mem_used_percent", "InstanceId", "i-1234567890abcdef0" ]
                ],
                "view": "timeSeries",
                "stacked": false,
                "region": "us-east-1",
                "title": "Memory Utilization",
                "period": 300
            }
        },
        {
            "type": "metric",
            "x": 12,
            "y": 6,
            "width": 12,
            "height": 6,
            "properties": {
                "metrics": [
                    [ "Bioinformatics/EC2", "disk_used_percent", "InstanceId", "i-1234567890abcdef0", "device", "nvme1n1" ],
                    [ "...", "xvda1" ]
                ],
                "view": "timeSeries",
                "stacked": false,
                "region": "us-east-1",
                "title": "Disk Utilization",
                "period": 300
            }
        }
    ]
}
```

## 📱 Real-time Monitoring

### Command Line Monitoring

Monitor your pipeline in real-time using these tools:

```bash
# Pipeline-specific monitoring script
cat > monitor_pipeline.sh << 'EOF'
#!/bin/bash

print_header() {
    echo "=================================================="
    echo "$(date): Mitochondrial Pipeline Monitoring"
    echo "=================================================="
}

show_pipeline_status() {
    echo "=== Pipeline Status ==="
    if [[ -f "mito_results/logs/aligned_jobs.log" ]]; then
        local completed=$(grep -c "Exitval:0" mito_results/logs/aligned_jobs.log 2>/dev/null || echo "0")
        local failed=$(grep -c "Exitval:[1-9]" mito_results/logs/aligned_jobs.log 2>/dev/null || echo "0")
        local running=$(jobs -r | wc -l)
        echo "Completed: $completed | Failed: $failed | Running: $running"
    else
        echo "No active jobs found"
    fi
}

show_resource_usage() {
    echo -e "\n=== Resource Usage ==="
    echo "CPU Usage:"
    top -bn1 | grep "Cpu(s)" | awk '{print $2 $3 $4}'
    
    echo -e "\nMemory Usage:"
    free -h | grep "Mem:" | awk '{printf "Used: %s/%s (%.1f%%)\n", $3, $2, ($3/$2)*100}'
    
    echo -e "\nDisk Usage:"
    df -h | grep -E "(nvme|xvda)" | awk '{printf "%s: %s/%s (%s)\n", $1, $3, $2, $5}'
    
    echo -e "\nNetwork Activity:"
    cat /proc/net/dev | grep "eth0" | awk '{printf "RX: %.1f MB | TX: %.1f MB\n", $2/1024/1024, $10/1024/1024}'
}

show_recent_activity() {
    echo -e "\n=== Recent Activity ==="
    if [[ -f "mito_results/aws_performance.log" ]]; then
        echo "Recent completions:"
        tail -5 mito_results/aws_performance.log | grep "SUCCESS"
        
        echo -e "\nRecent errors:"
        tail -5 mito_results/aws_performance.log | grep "ERROR" || echo "No recent errors"
    fi
}

# Main monitoring loop
while true; do
    clear
    print_header
    show_pipeline_status
    show_resource_usage
    show_recent_activity
    echo -e "\nPress Ctrl+C to exit"
    sleep 30
done
EOF

chmod +x monitor_pipeline.sh
./monitor_pipeline.sh
```

### System Resource Monitoring

```bash
# CPU monitoring
watch -n 5 'echo "=== CPU Usage ===" && top -bn1 | head -20'

# Memory monitoring
watch -n 5 'echo "=== Memory Usage ===" && free -h && echo "=== Top Memory Consumers ===" && ps aux --sort=-%mem | head -10'

# I/O monitoring
sudo iotop -o -d 5

# Network monitoring
sudo iftop -i eth0

# Process monitoring for pipeline
watch -n 10 'ps aux | grep -E "(parallel|sam-dump|fasterq-dump|bwa|samtools)" | grep -v grep'
```

### Log Monitoring

```bash
# Real-time log monitoring
tail -f mito_results/aws_performance.log

# Error monitoring
tail -f mito_results/aws_processing_errors.log

# Job status monitoring
watch -n 30 'parallel --joblog mito_results/logs/aligned_jobs.log --resume-failed --dry-run | head -10'

# Performance metrics extraction
grep "PERF" mito_results/aws_performance.log | tail -20
```

## 📈 Performance Metrics

### Key Performance Indicators (KPIs)

Track these critical metrics:

```bash
# Processing throughput
samples_per_hour = completed_samples / (pipeline_duration_hours)

# Resource efficiency  
cpu_efficiency = (cpu_used / cpu_available) * 100
memory_efficiency = (memory_used / memory_available) * 100
io_efficiency = (io_utilization / io_capacity) * 100

# Quality metrics
success_rate = (successful_samples / total_samples) * 100
failure_rate = (failed_samples / total_samples) * 100

# Cost efficiency
cost_per_sample = instance_cost / completed_samples
```

### Automated Metric Collection

```bash
# Create performance collector script
cat > collect_metrics.sh << 'EOF'
#!/bin/bash

METRICS_FILE="performance_metrics.json"
INSTANCE_ID=$(curl -s http://169.254.169.254/latest/meta-data/instance-id)
TIMESTAMP=$(date -u +"%Y-%m-%dT%H:%M:%SZ")

# Collect system metrics
CPU_USAGE=$(top -bn1 | grep "Cpu(s)" | awk '{print $2}' | sed 's/%us,//')
MEMORY_USAGE=$(free | grep Mem | awk '{printf "%.1f", ($3/$2) * 100.0}')
DISK_USAGE=$(df / | tail -1 | awk '{print $5}' | sed 's/%//')

# Collect pipeline metrics
if [[ -f "mito_results/logs/aligned_jobs.log" ]]; then
    COMPLETED=$(grep -c "Exitval:0" mito_results/logs/aligned_jobs.log 2>/dev/null || echo "0")
    FAILED=$(grep -c "Exitval:[1-9]" mito_results/logs/aligned_jobs.log 2>/dev/null || echo "0")
    TOTAL=$((COMPLETED + FAILED))
    SUCCESS_RATE=$(echo "scale=2; ($COMPLETED / $TOTAL) * 100" | bc -l 2>/dev/null || echo "0")
else
    COMPLETED=0
    FAILED=0
    TOTAL=0
    SUCCESS_RATE=0
fi

# Create JSON metrics
cat > "$METRICS_FILE" << EOF
{
    "timestamp": "$TIMESTAMP",
    "instance_id": "$INSTANCE_ID",
    "system_metrics": {
        "cpu_usage_percent": $CPU_USAGE,
        "memory_usage_percent": $MEMORY_USAGE,
        "disk_usage_percent": $DISK_USAGE
    },
    "pipeline_metrics": {
        "samples_completed": $COMPLETED,
        "samples_failed": $FAILED,
        "samples_total": $TOTAL,
        "success_rate_percent": $SUCCESS_RATE
    }
}
EOF

# Send to CloudWatch if AWS CLI is available
if command -v aws >/dev/null 2>&1; then
    aws cloudwatch put-metric-data \
        --namespace "Bioinformatics/Pipeline" \
        --metric-data \
        MetricName=CPUUsage,Value=$CPU_USAGE,Unit=Percent \
        MetricName=MemoryUsage,Value=$MEMORY_USAGE,Unit=Percent \
        MetricName=SamplesCompleted,Value=$COMPLETED,Unit=Count \
        MetricName=SuccessRate,Value=$SUCCESS_RATE,Unit=Percent
fi

echo "Metrics collected at $TIMESTAMP"
EOF

chmod +x collect_metrics.sh

# Run every 5 minutes
while true; do
    ./collect_metrics.sh
    sleep 300
done &
```

## 🚨 Alerting and Notifications

### CloudWatch Alarms

Set up alarms for critical conditions:

```bash
# High CPU usage alarm
aws cloudwatch put-metric-alarm \
    --alarm-name "BioinformaticsPipeline-HighCPU" \
    --alarm-description "High CPU usage in bioinformatics pipeline" \
    --metric-name CPUUtilization \
    --namespace AWS/EC2 \
    --statistic Average \
    --period 300 \
    --threshold 90 \
    --comparison-operator GreaterThanThreshold \
    --evaluation-periods 2 \
    --alarm-actions arn:aws:sns:us-east-1:123456789012:pipeline-alerts \
    --dimensions Name=InstanceId,Value=i-1234567890abcdef0

# Low processing rate alarm
aws cloudwatch put-metric-alarm \
    --alarm-name "BioinformaticsPipeline-LowThroughput" \
    --alarm-description "Low processing throughput" \
    --metric-name SamplesPerHour \
    --namespace Bioinformatics/MitoPipeline \
    --statistic Average \
    --period 1800 \
    --threshold 5 \
    --comparison-operator LessThanThreshold \
    --evaluation-periods 1 \
    --alarm-actions arn:aws:sns:us-east-1:123456789012:pipeline-alerts

# High failure rate alarm
aws cloudwatch put-metric-alarm \
    --alarm-name "BioinformaticsPipeline-HighFailureRate" \
    --alarm-description "High sample failure rate" \
    --metric-name FailureRate \
    --namespace Bioinformatics/MitoPipeline \
    --statistic Average \
    --period 900 \
    --threshold 20 \
    --comparison-operator GreaterThanThreshold \
    --evaluation-periods 1 \
    --alarm-actions arn:aws:sns:us-east-1:123456789012:pipeline-alerts

# Disk space alarm
aws cloudwatch put-metric-alarm \
    --alarm-name "BioinformaticsPipeline-DiskSpace" \
    --alarm-description "Low disk space" \
    --metric-name disk_used_percent \
    --namespace Bioinformatics/EC2 \
    --statistic Average \
    --period 300 \
    --threshold 85 \
    --comparison-operator GreaterThanThreshold \
    --evaluation-periods 1 \
    --alarm-actions arn:aws:sns:us-east-1:123456789012:pipeline-alerts \
    --dimensions Name=InstanceId,Value=i-1234567890abcdef0
```

### SNS Notifications

```bash
# Create SNS topic
aws sns create-topic --name pipeline-alerts

# Subscribe to email notifications
aws sns subscribe \
    --topic-arn arn:aws:sns:us-east-1:123456789012:pipeline-alerts \
    --protocol email \
    --notification-endpoint your-email@example.com
```

### Custom Alert Script

```bash
# Create custom alerting script
cat > alert_monitor.sh << 'EOF'
#!/bin/bash

ALERT_EMAIL="your-email@example.com"
INSTANCE_ID=$(curl -s http://169.254.169.254/latest/meta-data/instance-id)

send_alert() {
    local severity="$1"
    local message="$2"
    local timestamp=$(date)
    
    echo "[$timestamp] $severity: $message" >> pipeline_alerts.log
    
    # Send email if mail is configured
    if command -v mail >/dev/null 2>&1; then
        echo "Pipeline Alert - $severity

Instance: $INSTANCE_ID
Time: $timestamp
Message: $message

Please check the pipeline status and logs." | mail -s "Pipeline Alert: $severity" "$ALERT_EMAIL"
    fi
    
    # Send to CloudWatch Logs
    if command -v aws >/dev/null 2>&1; then
        aws logs put-log-events \
            --log-group-name BioinformaticsPipeline \
            --log-stream-name alerts \
            --log-events timestamp=$(date +%s)000,message="[$severity] $message"
    fi
}

check_disk_space() {
    local usage=$(df / | tail -1 | awk '{print $5}' | sed 's/%//')
    if [[ $usage -gt 90 ]]; then
        send_alert "CRITICAL" "Disk usage is $usage%"
    elif [[ $usage -gt 80 ]]; then
        send_alert "WARNING" "Disk usage is $usage%"
    fi
}

check_memory_usage() {
    local usage=$(free | grep Mem | awk '{printf "%.0f", ($3/$2) * 100.0}')
    if [[ $usage -gt 95 ]]; then
        send_alert "CRITICAL" "Memory usage is $usage%"
    elif [[ $usage -gt 85 ]]; then
        send_alert "WARNING" "Memory usage is $usage%"
    fi
}

check_pipeline_progress() {
    if [[ -f "mito_results/aws_performance.log" ]]; then
        local last_activity=$(stat -c %Y mito_results/aws_performance.log)
        local current_time=$(date +%s)
        local idle_time=$((current_time - last_activity))
        
        if [[ $idle_time -gt 3600 ]]; then  # 1 hour
            send_alert "WARNING" "No pipeline activity for $((idle_time/60)) minutes"
        fi
    fi
}

# Main monitoring loop
while true; do
    check_disk_space
    check_memory_usage
    check_pipeline_progress
    sleep 300  # Check every 5 minutes
done
EOF

chmod +x alert_monitor.sh
nohup ./alert_monitor.sh &
```

## 📊 Performance Analysis

### Throughput Analysis

```bash
# Analyze processing rates over time
cat > analyze_throughput.py << 'EOF'
#!/usr/bin/env python3
import re
import json
from datetime import datetime
import matplotlib.pyplot as plt

def parse_performance_log(filename):
    timestamps = []
    completed_samples = []
    
    with open(filename, 'r') as f:
        for line in f:
            if 'SUCCESS' in line and 'complete pipeline' in line:
                # Extract timestamp and sample ID
                match = re.search(r'\[(.*?)\].*?(SRR\w+)', line)
                if match:
                    timestamp_str = match.group(1)
                    sample_id = match.group(2)
                    
                    timestamp = datetime.strptime(timestamp_str, '%Y-%m-%d %H:%M:%S')
                    timestamps.append(timestamp)
                    completed_samples.append(sample_id)
    
    return timestamps, completed_samples

def calculate_throughput(timestamps, window_minutes=30):
    if len(timestamps) < 2:
        return [], []
    
    throughput_times = []
    throughput_rates = []
    
    for i in range(len(timestamps)):
        # Count samples completed in the last window_minutes
        current_time = timestamps[i]
        window_start = current_time - timedelta(minutes=window_minutes)
        
        samples_in_window = sum(1 for t in timestamps[:i+1] if t >= window_start)
        rate_per_hour = (samples_in_window / window_minutes) * 60
        
        throughput_times.append(current_time)
        throughput_rates.append(rate_per_hour)
    
    return throughput_times, throughput_rates

# Generate analysis
if __name__ == "__main__":
    timestamps, samples = parse_performance_log('mito_results/aws_performance.log')
    
    if timestamps:
        print(f"Total samples completed: {len(samples)}")
        print(f"Time range: {timestamps[0]} to {timestamps[-1]}")
        
        duration = timestamps[-1] - timestamps[0]
        overall_rate = len(samples) / (duration.total_seconds() / 3600)
        print(f"Overall throughput: {overall_rate:.2f} samples/hour")
        
        # Plot throughput over time
        times, rates = calculate_throughput(timestamps)
        
        plt.figure(figsize=(12, 6))
        plt.plot(times, rates, 'b-', linewidth=2)
        plt.title('Pipeline Throughput Over Time')
        plt.xlabel('Time')
        plt.ylabel('Samples per Hour')
        plt.grid(True, alpha=0.3)
        plt.xticks(rotation=45)
        plt.tight_layout()
        plt.savefig('throughput_analysis.png', dpi=300, bbox_inches='tight')
        print("Throughput plot saved as throughput_analysis.png")
EOF

python3 analyze_throughput.py
```

### Resource Utilization Analysis

```bash
# System resource analysis script
cat > analyze_resources.sh << 'EOF'
#!/bin/bash

echo "=== Resource Utilization Analysis ==="
echo "Date: $(date)"
echo "Instance: $(curl -s http://169.254.169.254/latest/meta-data/instance-type)"

# CPU analysis
echo -e "\n=== CPU Analysis ==="
echo "Current CPU usage:"
top -bn1 | grep "Cpu(s)"

echo -e "\nCPU load average:"
uptime

echo -e "\nTop CPU consumers:"
ps aux --sort=-%cpu | head -10

# Memory analysis  
echo -e "\n=== Memory Analysis ==="
echo "Memory overview:"
free -h

echo -e "\nTop memory consumers:"
ps aux --sort=-%mem | head -10

# Disk analysis
echo -e "\n=== Disk Analysis ==="
echo "Disk usage:"
df -h

echo -e "\nDisk I/O statistics:"
iostat -x 1 1

# Network analysis
echo -e "\n=== Network Analysis ==="
echo "Network interface statistics:"
cat /proc/net/dev

echo -e "\nActive connections:"
netstat -tuln | wc -l

# Process analysis
echo -e "\n=== Process Analysis ==="
echo "Pipeline-related processes:"
ps aux | grep -E "(parallel|sam-dump|fasterq-dump|bwa|samtools)" | grep -v grep

echo -e "\nTotal processes:"
ps aux | wc -l

# Performance recommendations
echo -e "\n=== Performance Recommendations ==="

CPU_USAGE=$(top -bn1 | grep "Cpu(s)" | awk '{print $2}' | sed 's/%us,//')
MEMORY_USAGE=$(free | grep Mem | awk '{printf "%.0f", ($3/$2) * 100.0}')

if [[ ${CPU_USAGE%.*} -lt 70 ]]; then
    echo "• CPU utilization is low ($CPU_USAGE%). Consider increasing parallel jobs."
elif [[ ${CPU_USAGE%.*} -gt 95 ]]; then
    echo "• CPU utilization is very high ($CPU_USAGE%). Consider reducing parallel jobs."
fi

if [[ $MEMORY_USAGE -lt 70 ]]; then
    echo "• Memory utilization is low ($MEMORY_USAGE%). System is not memory-bound."
elif [[ $MEMORY_USAGE -gt 90 ]]; then
    echo "• Memory utilization is high ($MEMORY_USAGE%). Consider reducing parallel jobs or increasing memory."
fi

DISK_USAGE=$(df / | tail -1 | awk '{print $5}' | sed 's/%//')
if [[ $DISK_USAGE -gt 80 ]]; then
    echo "• Disk usage is high ($DISK_USAGE%). Consider cleanup or additional storage."
fi
EOF

chmod +x analyze_resources.sh
./analyze_resources.sh
```

## 🏎️ Benchmarking

### Comprehensive Benchmark Suite

```bash
# Create comprehensive benchmark script
cat > benchmark_pipeline.sh << 'EOF'
#!/bin/bash

BENCHMARK_LOG="benchmark_results.log"
TIMESTAMP=$(date '+%Y-%m-%d %H:%M:%S')

log_result() {
    local test_name="$1"
    local result="$2"
    echo "[$TIMESTAMP] $test_name: $result" | tee -a "$BENCHMARK_LOG"
}

echo "=== Mitochondrial Pipeline Benchmark Suite ===" | tee "$BENCHMARK_LOG"
echo "Instance: $(curl -s http://169.254.169.254/latest/meta-data/instance-type)" | tee -a "$BENCHMARK_LOG"
echo "Started: $TIMESTAMP" | tee -a "$BENCHMARK_LOG"

# Test 1: CPU Performance
echo -e "\n1. CPU Performance Test..."
cpu_start=$(date +%s)
for i in {1..4}; do
    (yes > /dev/null &)
done
sleep 10
pkill yes
cpu_end=$(date +%s)
cpu_duration=$((cpu_end - cpu_start))
log_result "CPU_STRESS_TEST" "${cpu_duration}s for 4 parallel processes"

# Test 2: Memory Bandwidth
echo -e "\n2. Memory Bandwidth Test..."
memory_result=$(dd if=/dev/zero of=/dev/null bs=1M count=1000 2>&1 | grep "MB/s" | awk '{print $8 " " $9}')
log_result "MEMORY_BANDWIDTH" "$memory_result"

# Test 3: Disk I/O Performance
echo -e "\n3. Disk I/O Performance Test..."
write_result=$(dd if=/dev/zero of=/tmp/benchmark_test bs=1M count=1000 2>&1 | grep "MB/s" | awk '{print $8 " " $9}')
read_result=$(dd if=/tmp/benchmark_test of=/dev/null bs=1M 2>&1 | grep "MB/s" | awk '{print $8 " " $9}')
rm -f /tmp/benchmark_test
log_result "DISK_WRITE" "$write_result"
log_result "DISK_READ" "$read_result"

# Test 4: Network Performance (SRA access)
echo -e "\n4. Network Performance Test (SRA access)..."
network_start=$(date +%s)
timeout 60 sam-dump --header SRR13735263 | head -1000 > /dev/null 2>&1
network_end=$(date +%s)
network_duration=$((network_end - network_start))
log_result "SRA_NETWORK_ACCESS" "${network_duration}s for header download"

# Test 5: Tool Performance
echo -e "\n5. Bioinformatics Tool Performance..."

# Samtools test
samtools_start=$(date +%s)
echo ">test" > /tmp/test.fa
echo "ATCGATCGATCGATCG" >> /tmp/test.fa
samtools faidx /tmp/test.fa
samtools_end=$(date +%s)
samtools_duration=$((samtools_end - samtools_start))
log_result "SAMTOOLS_INDEX" "${samtools_duration}s"

# BWA test (if available)
if command -v bwa >/dev/null 2>&1; then
    bwa_start=$(date +%s)
    bwa index /tmp/test.fa >/dev/null 2>&1
    bwa_end=$(date +%s)
    bwa_duration=$((bwa_end - bwa_start))
    log_result "BWA_INDEX" "${bwa_duration}s"
fi

rm -f /tmp/test.fa*

# Test 6: Parallel Processing Capability
echo -e "\n6. Parallel Processing Test..."
parallel_start=$(date +%s)
seq 1 20 | parallel -j 4 "sleep 1"
parallel_end=$(date +%s)
parallel_duration=$((parallel_end - parallel_start))
log_result "PARALLEL_JOBS" "${parallel_duration}s for 20 jobs with 4 parallel slots"

# Test 7: Instance Store Performance (if available)
if ls /dev/nvme*n1 >/dev/null 2>&1; then
    echo -e "\n7. Instance Store Performance Test..."
    if mountpoint -q /mnt/nvme-temp; then
        nvme_write=$(dd if=/dev/zero of=/mnt/nvme-temp/nvme_test bs=1M count=1000 2>&1 | grep "MB/s" | awk '{print $8 " " $9}')
        nvme_read=$(dd if=/mnt/nvme-temp/nvme_test of=/dev/null bs=1M 2>&1 | grep "MB/s" | awk '{print $8 " " $9}')
        rm -f /mnt/nvme-temp/nvme_test
        log_result "NVME_WRITE" "$nvme_write"
        log_result "NVME_READ" "$nvme_read"
    else
        log_result "NVME_TEST" "Instance store not mounted"
    fi
else
    log_result "NVME_TEST" "No instance store available"
fi

# Summary
echo -e "\n=== Benchmark Summary ===" | tee -a "$BENCHMARK_LOG"
total_cores=$(nproc)
total_memory=$(free -g | awk '/^Mem:/{print $2}')
log_result "SYSTEM_SPECS" "${total_cores} cores, ${total_memory}GB RAM"

echo -e "\nBenchmark completed. Results saved to: $BENCHMARK_LOG"
EOF

chmod +x benchmark_pipeline.sh
./benchmark_pipeline.sh
```

### Performance Comparison

```bash
# Compare performance across different configurations
cat > compare_performance.sh << 'EOF'
#!/bin/bash

echo "=== Performance Comparison Tool ==="

# Test different parallel job configurations
CONFIGS=("2" "4" "6" "8")
TEST_SRRS=("SRR13735263" "SRR13735264")

for config in "${CONFIGS[@]}"; do
    echo -e "\n--- Testing with $config parallel jobs ---"
    
    # Create test SRR list
    printf "%s\n" "${TEST_SRRS[@]}" > test_srr_list.txt
    
    # Run benchmark
    start_time=$(date +%s)
    PARALLEL_JOBS=$config timeout 1800 ./seqGet_aws.sh test_srr_list.txt >/dev/null 2>&1
    end_time=$(date +%s)
    duration=$((end_time - start_time))
    
    # Count successful completions
    completed=$(find mito_results/mito_fasta -name "*_mito_sequences.fasta" | wc -l)
    
    echo "Config: $config jobs | Duration: ${duration}s | Completed: $completed"
    
    # Cleanup for next test
    rm -rf mito_results/
done

rm -f test_srr_list.txt
EOF

chmod +x compare_performance.sh
```

## 🛠️ Optimization Strategies

### Automatic Performance Tuning

```bash
# Create auto-tuning script
cat > auto_tune.sh << 'EOF'
#!/bin/bash

echo "=== Automatic Performance Tuning ==="

# Detect system resources
TOTAL_CORES=$(nproc)
TOTAL_MEMORY_GB=$(free -g | awk '/^Mem:/{print $2}')
INSTANCE_TYPE=$(curl -s http://169.254.169.254/latest/meta-data/instance-type)

echo "System: $INSTANCE_TYPE with $TOTAL_CORES cores, ${TOTAL_MEMORY_GB}GB RAM"

# Calculate optimal configuration
if [[ $TOTAL_CORES -ge 32 ]]; then
    OPTIMAL_JOBS=12
elif [[ $TOTAL_CORES -ge 16 ]]; then
    OPTIMAL_JOBS=8
elif [[ $TOTAL_CORES -ge 8 ]]; then
    OPTIMAL_JOBS=4
else
    OPTIMAL_JOBS=2
fi

OPTIMAL_THREADS_PER_JOB=$((TOTAL_CORES / OPTIMAL_JOBS))
OPTIMAL_THREADS_PER_JOB=$((OPTIMAL_THREADS_PER_JOB > 1 ? OPTIMAL_THREADS_PER_JOB : 1))

OPTIMAL_MEMORY_PER_JOB=$((TOTAL_MEMORY_GB / OPTIMAL_JOBS))
OPTIMAL_MEMORY_PER_JOB=$((OPTIMAL_MEMORY_PER_JOB > 2 ? OPTIMAL_MEMORY_PER_JOB : 2))

echo "Recommended configuration:"
echo "  PARALLEL_JOBS=$OPTIMAL_JOBS"
echo "  THREADS_PER_JOB=$OPTIMAL_THREADS_PER_JOB"
echo "  MEMORY_PER_JOB=${OPTIMAL_MEMORY_PER_JOB}G"

# Update pipeline configuration
cat > pipeline_config.sh << EOF
export PARALLEL_JOBS=$OPTIMAL_JOBS
export THREADS_PER_JOB=$OPTIMAL_THREADS_PER_JOB
export MEMORY_PER_JOB=${OPTIMAL_MEMORY_PER_JOB}
EOF

echo "Configuration saved to pipeline_config.sh"
echo "Source this file before running the pipeline: source pipeline_config.sh"
EOF

chmod +x auto_tune.sh
./auto_tune.sh
```

### Dynamic Resource Scaling

```bash
# Create dynamic scaling script
cat > dynamic_scaling.sh << 'EOF'
#!/bin/bash

SCALE_UP_THRESHOLD=60    # CPU usage % to scale up
SCALE_DOWN_THRESHOLD=30  # CPU usage % to scale down
CHECK_INTERVAL=300       # Check every 5 minutes

current_jobs=${PARALLEL_JOBS:-4}
max_jobs=$(($(nproc) / 2))
min_jobs=1

while true; do
    # Get current CPU usage
    cpu_usage=$(top -bn1 | grep "Cpu(s)" | awk '{print $2}' | sed 's/%us,//' | cut -d. -f1)
    
    echo "Current CPU usage: $cpu_usage%, Parallel jobs: $current_jobs"
    
    if [[ $cpu_usage -lt $SCALE_DOWN_THRESHOLD && $current_jobs -gt $min_jobs ]]; then
        # Scale down
        new_jobs=$((current_jobs - 1))
        echo "Scaling down to $new_jobs parallel jobs"
        export PARALLEL_JOBS=$new_jobs
        current_jobs=$new_jobs
        
    elif [[ $cpu_usage -gt $SCALE_UP_THRESHOLD && $current_jobs -lt $max_jobs ]]; then
        # Scale up
        new_jobs=$((current_jobs + 1))
        echo "Scaling up to $new_jobs parallel jobs"
        export PARALLEL_JOBS=$new_jobs
        current_jobs=$new_jobs
    fi
    
    sleep $CHECK_INTERVAL
done
EOF

chmod +x dynamic_scaling.sh
```

## 🔧 Troubleshooting Performance Issues

### Common Performance Problems

#### 1. Low CPU Utilization

```bash
# Diagnosis
echo "=== CPU Utilization Diagnosis ==="
echo "Current CPU usage:"
top -bn1 | head -20

echo -e "\nActive pipeline processes:"
ps aux | grep -E "(parallel|sam-dump|fasterq-dump|bwa|samtools)" | grep -v grep

# Solutions
echo -e "\n=== Solutions ==="
echo "1. Increase parallel jobs: export PARALLEL_JOBS=8"
echo "2. Check if jobs are I/O bound rather than CPU bound"
echo "3. Verify all CPU cores are being used: htop"
```

#### 2. High Memory Usage

```bash
# Diagnosis
echo "=== Memory Usage Diagnosis ==="
echo "Memory overview:"
free -h

echo -e "\nTop memory consumers:"
ps aux --sort=-%mem | head -10

echo -e "\nMemory per parallel job:"
parallel_jobs=${PARALLEL_JOBS:-4}
total_memory_gb=$(free -g | awk '/^Mem:/{print $2}')
memory_per_job=$((total_memory_gb / parallel_jobs))
echo "Available memory per job: ${memory_per_job}GB"

# Solutions
echo -e "\n=== Solutions ==="
echo "1. Reduce parallel jobs: export PARALLEL_JOBS=2"
echo "2. Increase instance memory or use memory-optimized instance"
echo "3. Clean up temporary files: rm -rf /tmp/sra-cache-*"
```

#### 3. Slow Network Downloads

```bash
# Diagnosis
echo "=== Network Performance Diagnosis ==="
echo "Testing SRA S3 access:"
time curl -I https://sra-pub-run-odp.s3.amazonaws.com/

echo -e "\nTesting direct SRA access:"
time timeout 30 sam-dump --header SRR13735263 | head -5

echo -e "\nNetwork interface status:"
ip link show

# Solutions
echo -e "\n=== Solutions ==="
echo "1. Verify Enhanced Networking is enabled"
echo "2. Check security group allows HTTPS traffic"
echo "3. Use instance in same region as SRA data (us-east-1)"
echo "4. Consider using different SRA access method"
```

#### 4. Disk I/O Bottlenecks

```bash
# Diagnosis
echo "=== Disk I/O Diagnosis ==="
echo "Disk usage:"
df -h

echo -e "\nDisk I/O statistics:"
iostat -x 1 3

echo -e "\nActive I/O processes:"
sudo iotop -o -n 3

# Solutions
echo -e "\n=== Solutions ==="
echo "1. Use instance store (NVMe) for temporary files"
echo "2. Increase EBS volume IOPS and throughput"
echo "3. Use multiple EBS volumes with software RAID"
echo "4. Clean up old results: find mito_results -name '*.bam' -mtime +7 -delete"
```

### Performance Debugging Toolkit

```bash
# Create comprehensive debugging script
cat > debug_performance.sh << 'EOF'
#!/bin/bash

echo "=== Performance Debugging Toolkit ==="
echo "Timestamp: $(date)"
echo "Instance: $(curl -s http://169.254.169.254/latest/meta-data/instance-type)"

# System overview
echo -e "\n1. SYSTEM OVERVIEW"
echo "Uptime: $(uptime)"
echo "Load average: $(cat /proc/loadavg)"
echo "CPU cores: $(nproc)"
echo "Memory: $(free -h | grep Mem)"

# Resource utilization
echo -e "\n2. RESOURCE UTILIZATION"
echo "CPU usage (last 10 seconds):"
sar -u 1 10 | tail -1

echo -e "\nMemory usage:"
free -h

echo -e "\nDisk usage:"
df -h

echo -e "\nNetwork usage:"
cat /proc/net/dev | grep eth0

# Process analysis
echo -e "\n3. PROCESS ANALYSIS"
echo "Top CPU consumers:"
ps aux --sort=-%cpu | head -10

echo -e "\nTop memory consumers:"
ps aux --sort=-%mem | head -10

echo -e "\nPipeline processes:"
ps aux | grep -E "(parallel|sam-dump|fasterq-dump|bwa|samtools)" | grep -v grep

# I/O analysis
echo -e "\n4. I/O ANALYSIS"
echo "Disk I/O stats:"
iostat -x 1 1

echo -e "\nNetwork connections:"
netstat -tuln | wc -l

# Pipeline-specific analysis
echo -e "\n5. PIPELINE ANALYSIS"
if [[ -f "mito_results/logs/aligned_jobs.log" ]]; then
    completed=$(grep -c "Exitval:0" mito_results/logs/aligned_jobs.log 2>/dev/null || echo "0")
    failed=$(grep -c "Exitval:[1-9]" mito_results/logs/aligned_jobs.log 2>/dev/null || echo "0")
    running=$(jobs -r | wc -l)
    echo "Job status - Completed: $completed, Failed: $failed, Running: $running"
    
    if [[ -f "mito_results/aws_performance.log" ]]; then
        echo "Recent errors:"
        grep "ERROR" mito_results/aws_performance.log | tail -5
        
        echo -e "\nRecent completions:"
        grep "SUCCESS.*complete pipeline" mito_results/aws_performance.log | tail -5
    fi
else
    echo "No job logs found"
fi

# Recommendations
echo -e "\n6. RECOMMENDATIONS"
cpu_usage=$(top -bn1 | grep "Cpu(s)" | awk '{print $2}' | sed 's/%us,//' | cut -d. -f1)
memory_usage=$(free | grep Mem | awk '{printf "%.0f", ($3/$2) * 100.0}')

echo "Current resource usage: CPU ${cpu_usage}%, Memory ${memory_usage}%"

if [[ $cpu_usage -lt 60 ]]; then
    echo "• Consider increasing parallel jobs for better CPU utilization"
fi

if [[ $memory_usage -gt 85 ]]; then
    echo "• Consider reducing parallel jobs or increasing instance memory"
fi

if [[ -f "mito_results/aws_performance.log" ]]; then
    recent_errors=$(grep "ERROR" mito_results/aws_performance.log | tail -10 | wc -l)
    if [[ $recent_errors -gt 5 ]]; then
        echo "• High error rate detected - check error logs and network connectivity"
    fi
fi
EOF

chmod +x debug_performance.sh
./debug_performance.sh
```

This comprehensive performance monitoring guide provides all the tools and strategies needed to optimize your mitochondrial pipeline performance on AWS EC2. Regular monitoring and analysis will help you achieve maximum throughput while maintaining cost efficiency.
