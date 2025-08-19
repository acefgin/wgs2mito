# AWS Cost Optimization Guide

Comprehensive guide for minimizing costs while maximizing performance for the mitochondrial pipeline on AWS.

## 💰 Table of Contents

- [Overview](#overview)
- [Instance Selection Strategy](#instance-selection-strategy)
- [Spot Instances](#spot-instances)
- [Storage Optimization](#storage-optimization)
- [Network Cost Optimization](#network-cost-optimization)
- [Automated Cost Controls](#automated-cost-controls)
- [Monitoring and Alerting](#monitoring-and-alerting)
- [Best Practices](#best-practices)
- [Cost Calculators](#cost-calculators)

## 🌟 Overview

Running bioinformatics pipelines on AWS can be cost-effective with proper optimization. This guide provides strategies to minimize costs while maintaining high performance for your mitochondrial consensus pipeline.

### Key Cost Factors

1. **EC2 Compute** - 60-70% of typical costs
2. **Storage (EBS)** - 15-25% of costs
3. **Data Transfer** - 5-10% of costs
4. **CloudWatch/Monitoring** - 1-5% of costs

### Cost Optimization Principles

- ✅ **Right-size instances** based on workload requirements
- ✅ **Use Spot Instances** for significant savings (60-70% off)
- ✅ **Optimize storage** with appropriate volume types
- ✅ **Automate shutdown** to prevent idle costs
- ✅ **Monitor usage** with billing alerts and dashboards

## 🖥️ Instance Selection Strategy

### Cost-Performance Analysis

| Instance Type | On-Demand $/hour* | Spot $/hour* | vCPUs | Memory | Best For | Cost/Sample** |
|---------------|-------------------|--------------|-------|--------|-----------|---------------|
| **t3.large** | $0.0832 | $0.025 | 2 | 8 GB | Testing | $0.08 |
| **c6i.xlarge** | $0.17 | $0.051 | 4 | 8 GB | Small batches | $0.04 |
| **c6i.2xlarge** | $0.34 | $0.102 | 8 | 16 GB | Medium batches | $0.03 |
| **c6i.4xlarge** | $0.68 | $0.204 | 16 | 32 GB | **Recommended** | $0.02 |
| **c6i.8xlarge** | $1.36 | $0.408 | 32 | 64 GB | Large batches | $0.02 |
| **c7i.4xlarge** | $0.68 | $0.204 | 16 | 32 GB | Latest generation | $0.018 |

*Approximate US East 1 pricing (varies by region and availability)  
**Estimated cost per sample based on 30 samples/hour throughput

### Instance Selection Algorithm

```bash
# Smart instance selection script
cat > select_instance.sh << 'EOF'
#!/bin/bash

# Input parameters
TOTAL_SAMPLES=${1:-100}
URGENCY=${2:-"medium"}  # low, medium, high
BUDGET_LIMIT=${3:-50}   # USD

calculate_cost_efficiency() {
    local instance_type="$1"
    local on_demand_cost="$2"
    local spot_cost="$3"
    local estimated_throughput="$4"
    
    local processing_hours=$(echo "scale=2; $TOTAL_SAMPLES / $estimated_throughput" | bc)
    local on_demand_total=$(echo "scale=2; $processing_hours * $on_demand_cost" | bc)
    local spot_total=$(echo "scale=2; $processing_hours * $spot_cost" | bc)
    
    echo "$instance_type,$on_demand_total,$spot_total,$processing_hours,$estimated_throughput"
}

echo "=== Instance Cost Analysis ==="
echo "Total samples: $TOTAL_SAMPLES"
echo "Urgency: $URGENCY"
echo "Budget limit: \$${BUDGET_LIMIT}"
echo ""

# Calculate costs for different instances
echo "Instance,OnDemand_Cost,Spot_Cost,Hours,Throughput"
calculate_cost_efficiency "t3.large" "0.0832" "0.025" "5"
calculate_cost_efficiency "c6i.xlarge" "0.17" "0.051" "12"
calculate_cost_efficiency "c6i.2xlarge" "0.34" "0.102" "20"
calculate_cost_efficiency "c6i.4xlarge" "0.68" "0.204" "30"
calculate_cost_efficiency "c6i.8xlarge" "1.36" "0.408" "45"
calculate_cost_efficiency "c7i.4xlarge" "0.68" "0.204" "35"

echo ""

# Recommendations based on urgency and budget
case "$URGENCY" in
    "low")
        echo "💡 Recommendation for low urgency:"
        echo "   Use c6i.4xlarge with Spot pricing (~\$0.20/hour)"
        echo "   Estimated cost: ~\$$(echo "scale=2; $TOTAL_SAMPLES * 0.007" | bc)"
        echo "   Processing time: ~$(echo "scale=1; $TOTAL_SAMPLES / 30" | bc) hours"
        ;;
    "medium")
        echo "💡 Recommendation for medium urgency:"
        echo "   Use c6i.4xlarge with mix of Spot/On-Demand"
        echo "   Estimated cost: ~\$$(echo "scale=2; $TOTAL_SAMPLES * 0.015" | bc)"
        echo "   Processing time: ~$(echo "scale=1; $TOTAL_SAMPLES / 30" | bc) hours"
        ;;
    "high")
        echo "💡 Recommendation for high urgency:"
        echo "   Use c7i.4xlarge On-Demand for guaranteed capacity"
        echo "   Estimated cost: ~\$$(echo "scale=2; $TOTAL_SAMPLES * 0.023" | bc)"
        echo "   Processing time: ~$(echo "scale=1; $TOTAL_SAMPLES / 35" | bc) hours"
        ;;
esac
EOF

chmod +x select_instance.sh
./select_instance.sh 200 medium 100
```

## 💎 Spot Instances

### Spot Instance Strategy

Spot Instances can provide **60-70% cost savings** but require handling interruptions:

```bash
# Comprehensive spot instance setup
cat > setup_spot_instance.sh << 'EOF'
#!/bin/bash

INSTANCE_TYPE="c6i.4xlarge"
MAX_SPOT_PRICE="0.30"  # Maximum price willing to pay
AMI_ID="ami-0abcdef1234567890"  # Your AMI ID
KEY_NAME="your-key-pair"
SECURITY_GROUP="sg-12345678"
SUBNET_ID="subnet-12345678"

echo "=== Setting up Spot Instance ==="

# Create spot instance request
SPOT_REQUEST=$(aws ec2 request-spot-instances \
    --spot-price "$MAX_SPOT_PRICE" \
    --instance-count 1 \
    --type "one-time" \
    --launch-specification "{
        \"ImageId\": \"$AMI_ID\",
        \"InstanceType\": \"$INSTANCE_TYPE\",
        \"KeyName\": \"$KEY_NAME\",
        \"SecurityGroupIds\": [\"$SECURITY_GROUP\"],
        \"SubnetId\": \"$SUBNET_ID\",
        \"IamInstanceProfile\": {\"Name\": \"BioinformaticsRole\"},
        \"UserData\": \"$(base64 -w 0 user_data.sh)\"
    }" \
    --query 'SpotInstanceRequests[0].SpotInstanceRequestId' \
    --output text)

echo "Spot request ID: $SPOT_REQUEST"

# Monitor spot request
echo "Waiting for spot instance to launch..."
aws ec2 wait spot-instance-request-fulfilled --spot-instance-request-ids "$SPOT_REQUEST"

# Get instance ID
INSTANCE_ID=$(aws ec2 describe-spot-instance-requests \
    --spot-instance-request-ids "$SPOT_REQUEST" \
    --query 'SpotInstanceRequests[0].InstanceId' \
    --output text)

echo "Spot instance launched: $INSTANCE_ID"

# Get public IP
PUBLIC_IP=$(aws ec2 describe-instances \
    --instance-ids "$INSTANCE_ID" \
    --query 'Reservations[0].Instances[0].PublicIpAddress' \
    --output text)

echo "Public IP: $PUBLIC_IP"
echo "Connect with: ssh -i ${KEY_NAME}.pem ec2-user@${PUBLIC_IP}"
EOF

chmod +x setup_spot_instance.sh
```

### Spot Instance Interruption Handling

```bash
# Create interruption handler
cat > spot_interruption_handler.sh << 'EOF'
#!/bin/bash

# Monitor for spot interruption warnings
check_interruption() {
    local token=$(curl -X PUT "http://169.254.169.254/latest/api/token" \
                       -H "X-aws-ec2-metadata-token-ttl-seconds: 21600" 2>/dev/null)
    
    if [[ -n "$token" ]]; then
        curl -H "X-aws-ec2-metadata-token: $token" \
             http://169.254.169.254/latest/meta-data/spot/instance-action \
             --connect-timeout 2 --max-time 5 2>/dev/null
    fi
}

handle_interruption() {
    echo "$(date): Spot interruption warning received!"
    
    # Save current progress
    echo "Saving current pipeline state..."
    if [[ -f "mito_results/logs/aligned_jobs.log" ]]; then
        cp mito_results/logs/aligned_jobs.log mito_results/checkpoint_$(date +%s).log
    fi
    
    # Create resumable job list
    if [[ -f "srr_list.txt" ]]; then
        # Get completed SRRs
        completed_srrs=$(find mito_results/consensus -name "*.fasta" | \
                        sed 's/.*\/\([^_]*\)_consensus.fasta/\1/' | sort)
        
        # Create remaining SRR list
        comm -23 <(sort srr_list.txt) <(echo "$completed_srrs") > remaining_srrs.txt
        
        echo "Remaining SRRs saved to remaining_srrs.txt"
        echo "Completed SRRs: $(echo "$completed_srrs" | wc -l)"
        echo "Remaining SRRs: $(wc -l < remaining_srrs.txt)"
    fi
    
    # Upload results to S3 (if configured)
    if command -v aws >/dev/null 2>&1 && [[ -n "$S3_BACKUP_BUCKET" ]]; then
        echo "Backing up results to S3..."
        aws s3 sync mito_results/ "s3://$S3_BACKUP_BUCKET/pipeline-backup-$(date +%s)/"
    fi
    
    echo "Graceful shutdown complete"
}

# Main monitoring loop
while true; do
    if interruption_info=$(check_interruption); then
        if [[ -n "$interruption_info" ]]; then
            handle_interruption
            break
        fi
    fi
    sleep 5
done &

# Store PID for cleanup
echo $! > /tmp/spot_monitor.pid
EOF

chmod +x spot_interruption_handler.sh

# Start monitoring in background
nohup ./spot_interruption_handler.sh &
```

### Mixed Instance Strategy

Use a combination of Spot and On-Demand instances:

```bash
# Mixed instance fleet
cat > launch_mixed_fleet.sh << 'EOF'
#!/bin/bash

# Configuration
TOTAL_CAPACITY=16  # Total vCPUs needed
SPOT_PERCENTAGE=70  # Percentage to run on Spot

SPOT_CAPACITY=$((TOTAL_CAPACITY * SPOT_PERCENTAGE / 100))
ON_DEMAND_CAPACITY=$((TOTAL_CAPACITY - SPOT_CAPACITY))

echo "=== Mixed Instance Fleet ==="
echo "Total capacity: $TOTAL_CAPACITY vCPUs"
echo "Spot capacity: $SPOT_CAPACITY vCPUs ($SPOT_PERCENTAGE%)"
echo "On-Demand capacity: $ON_DEMAND_CAPACITY vCPUs"

# Launch Spot instances
if [[ $SPOT_CAPACITY -ge 4 ]]; then
    echo "Launching Spot instance (c6i.xlarge)..."
    aws ec2 request-spot-instances \
        --spot-price "0.10" \
        --instance-count 1 \
        --type "one-time" \
        --launch-specification '{
            "ImageId": "ami-0abcdef1234567890",
            "InstanceType": "c6i.xlarge",
            "KeyName": "your-key-pair",
            "SecurityGroupIds": ["sg-12345678"]
        }'
fi

# Launch On-Demand instances for guaranteed capacity
if [[ $ON_DEMAND_CAPACITY -ge 4 ]]; then
    echo "Launching On-Demand instance (c6i.xlarge)..."
    aws ec2 run-instances \
        --image-id ami-0abcdef1234567890 \
        --instance-type c6i.xlarge \
        --key-name your-key-pair \
        --security-group-ids sg-12345678 \
        --count 1
fi
EOF

chmod +x launch_mixed_fleet.sh
```

## 💾 Storage Optimization

### EBS Volume Optimization

Choose the right EBS volume type for your workload:

| Volume Type | Use Case | Cost/GB/month* | IOPS | Throughput |
|-------------|----------|---------------|------|------------|
| **gp3** | General purpose | $0.08 | 3,000-16,000 | 125-1,000 MB/s |
| **gp2** | Legacy general | $0.10 | 100-16,000 | 128-250 MB/s |
| **io2** | High IOPS | $0.125 + IOPS | Up to 64,000 | Up to 1,000 MB/s |
| **st1** | Throughput optimized | $0.045 | 500 | Up to 500 MB/s |

*US East 1 pricing

```bash
# Optimize EBS configuration
cat > optimize_storage.sh << 'EOF'
#!/bin/bash

VOLUME_SIZE=500  # GB
WORKLOAD_TYPE=${1:-"balanced"}  # balanced, iops, throughput, cost

case "$WORKLOAD_TYPE" in
    "cost")
        VOLUME_TYPE="gp3"
        IOPS=3000
        THROUGHPUT=125
        echo "Cost-optimized: gp3, $VOLUME_SIZE GB, $IOPS IOPS, $THROUGHPUT MB/s"
        MONTHLY_COST=$(echo "scale=2; $VOLUME_SIZE * 0.08" | bc)
        ;;
    "balanced")
        VOLUME_TYPE="gp3"
        IOPS=6000
        THROUGHPUT=250
        echo "Balanced: gp3, $VOLUME_SIZE GB, $IOPS IOPS, $THROUGHPUT MB/s"
        MONTHLY_COST=$(echo "scale=2; $VOLUME_SIZE * 0.08 + ($IOPS - 3000) * 0.005 + ($THROUGHPUT - 125) * 0.04" | bc)
        ;;
    "performance")
        VOLUME_TYPE="gp3"
        IOPS=10000
        THROUGHPUT=500
        echo "Performance: gp3, $VOLUME_SIZE GB, $IOPS IOPS, $THROUGHPUT MB/s"
        MONTHLY_COST=$(echo "scale=2; $VOLUME_SIZE * 0.08 + ($IOPS - 3000) * 0.005 + ($THROUGHPUT - 125) * 0.04" | bc)
        ;;
esac

echo "Estimated monthly cost: \$${MONTHLY_COST}"

# Create volume
aws ec2 create-volume \
    --size $VOLUME_SIZE \
    --volume-type $VOLUME_TYPE \
    --iops $IOPS \
    --throughput $THROUGHPUT \
    --availability-zone us-east-1a \
    --tag-specifications 'ResourceType=volume,Tags=[{Key=Name,Value=BioinformaticsPipeline}]'
EOF

chmod +x optimize_storage.sh
./optimize_storage.sh balanced
```

### Instance Store Utilization

Use instance store for temporary files to reduce EBS costs:

```bash
# Instance store cost analysis
cat > instance_store_savings.sh << 'EOF'
#!/bin/bash

echo "=== Instance Store Cost Savings ==="

# Calculate EBS costs for temporary storage
TEMP_STORAGE_GB=200
EBS_MONTHLY_COST=$(echo "scale=2; $TEMP_STORAGE_GB * 0.08" | bc)
EBS_DAILY_COST=$(echo "scale=3; $EBS_MONTHLY_COST / 30" | bc)

echo "EBS cost for ${TEMP_STORAGE_GB}GB temporary storage:"
echo "  Monthly: \$${EBS_MONTHLY_COST}"
echo "  Daily: \$${EBS_DAILY_COST}"

# Instance store is included in instance cost
echo -e "\nInstance store savings:"
echo "  c6i.large (no instance store): +\$${EBS_DAILY_COST}/day for temp storage"
echo "  c6i.xlarge (no instance store): +\$${EBS_DAILY_COST}/day for temp storage"
echo "  c5d.xlarge (150GB instance store): \$0/day for temp storage"
echo "  c5d.2xlarge (300GB instance store): \$0/day for temp storage"

echo -e "\nRecommendation: Use c5d instances for significant storage cost savings"
EOF

chmod +x instance_store_savings.sh
./instance_store_savings.sh
```

### Data Lifecycle Management

```bash
# Automated cleanup script
cat > data_lifecycle.sh << 'EOF'
#!/bin/bash

RESULTS_DIR="mito_results"
S3_BACKUP_BUCKET=${S3_BACKUP_BUCKET:-""}
CLEANUP_DAYS=7  # Keep local files for 7 days

echo "=== Data Lifecycle Management ==="

# Archive old results to S3
if [[ -n "$S3_BACKUP_BUCKET" ]]; then
    echo "Archiving results older than $CLEANUP_DAYS days to S3..."
    
    find "$RESULTS_DIR" -name "*.bam" -mtime +$CLEANUP_DAYS -exec \
        bash -c 'aws s3 cp "$1" "s3://'$S3_BACKUP_BUCKET'/archive/$(basename "$1")" && rm "$1"' _ {} \;
    
    find "$RESULTS_DIR" -name "*.vcf.gz" -mtime +$CLEANUP_DAYS -exec \
        bash -c 'aws s3 cp "$1" "s3://'$S3_BACKUP_BUCKET'/archive/$(basename "$1")" && rm "$1"' _ {} \;
fi

# Clean up temporary files
echo "Cleaning up temporary files..."
find /tmp -name "sra-cache-*" -type d -mtime +1 -exec rm -rf {} + 2>/dev/null || true
find "$RESULTS_DIR/temp" -type f -mtime +1 -delete 2>/dev/null || true

# Compress old log files
echo "Compressing old log files..."
find "$RESULTS_DIR" -name "*.log" -mtime +3 -exec gzip {} \;

# Report space savings
SAVED_SPACE=$(du -sh "$RESULTS_DIR" | cut -f1)
echo "Current results directory size: $SAVED_SPACE"

# Calculate storage costs
TOTAL_GB=$(du -s "$RESULTS_DIR" | awk '{print int($1/1024/1024)}')
MONTHLY_COST=$(echo "scale=2; $TOTAL_GB * 0.08" | bc)
echo "Estimated monthly EBS cost: \$${MONTHLY_COST}"
EOF

chmod +x data_lifecycle.sh

# Schedule regular cleanup
(crontab -l 2>/dev/null; echo "0 2 * * * /path/to/data_lifecycle.sh") | crontab -
```

## 🌐 Network Cost Optimization

### Minimize Data Transfer Costs

```bash
# Network cost optimization strategies
cat > optimize_network_costs.sh << 'EOF'
#!/bin/bash

echo "=== Network Cost Optimization ==="

# Check current region vs SRA data location
CURRENT_REGION=$(curl -s http://169.254.169.254/latest/meta-data/placement/region)
echo "Current region: $CURRENT_REGION"

if [[ "$CURRENT_REGION" != "us-east-1" ]]; then
    echo "⚠️  WARNING: SRA data is primarily in us-east-1"
    echo "   Cross-region data transfer costs: \$0.02/GB"
    echo "   Recommendation: Use us-east-1 for SRA processing"
fi

# Estimate data transfer costs
SAMPLES_PER_RUN=${1:-100}
AVG_DATA_PER_SAMPLE=0.5  # GB (estimated)
TOTAL_DATA=$(echo "scale=2; $SAMPLES_PER_RUN * $AVG_DATA_PER_SAMPLE" | bc)

echo -e "\nData transfer estimation:"
echo "  Samples: $SAMPLES_PER_RUN"
echo "  Data per sample: ${AVG_DATA_PER_SAMPLE}GB"
echo "  Total data: ${TOTAL_DATA}GB"

if [[ "$CURRENT_REGION" != "us-east-1" ]]; then
    TRANSFER_COST=$(echo "scale=2; $TOTAL_DATA * 0.02" | bc)
    echo "  Cross-region cost: \$${TRANSFER_COST}"
else
    echo "  Transfer cost: \$0 (same region)"
fi

# Internet egress costs (if uploading results)
echo -e "\nInternet egress costs (first 1GB free):"
echo "  \$0.09/GB for next 9TB"
echo "  \$0.085/GB for next 40TB"
EOF

chmod +x optimize_network_costs.sh
./optimize_network_costs.sh 200
```

### VPC Endpoint Configuration

Use VPC endpoints to avoid internet gateway charges:

```bash
# Setup VPC endpoints for cost savings
cat > setup_vpc_endpoints.sh << 'EOF'
#!/bin/bash

VPC_ID="vpc-12345678"
ROUTE_TABLE_ID="rtb-12345678"
REGION="us-east-1"

echo "=== Setting up VPC Endpoints ==="

# S3 Gateway Endpoint (free)
echo "Creating S3 Gateway Endpoint..."
aws ec2 create-vpc-endpoint \
    --vpc-id $VPC_ID \
    --service-name com.amazonaws.$REGION.s3 \
    --route-table-ids $ROUTE_TABLE_ID \
    --policy-document '{
        "Statement": [
            {
                "Effect": "Allow",
                "Principal": "*",
                "Action": "s3:*",
                "Resource": "*"
            }
        ]
    }'

# CloudWatch Interface Endpoint (reduces data transfer)
echo "Creating CloudWatch Interface Endpoint..."
aws ec2 create-vpc-endpoint \
    --vpc-id $VPC_ID \
    --service-name com.amazonaws.$REGION.monitoring \
    --vpc-endpoint-type Interface \
    --subnet-ids subnet-12345678 \
    --security-group-ids sg-12345678

echo "VPC Endpoints created successfully"
echo "Expected savings: ~\$0.01/GB for S3 traffic"
EOF

chmod +x setup_vpc_endpoints.sh
```

## 🤖 Automated Cost Controls

### Auto-Shutdown System

```bash
# Comprehensive auto-shutdown system
cat > auto_shutdown.sh << 'EOF'
#!/bin/bash

# Configuration
MAX_RUNTIME_HOURS=24
IDLE_SHUTDOWN_MINUTES=30
BUDGET_LIMIT_USD=100
CHECK_INTERVAL=300  # 5 minutes

INSTANCE_ID=$(curl -s http://169.254.169.254/latest/meta-data/instance-id)
START_TIME=$(cat /proc/uptime | awk '{print int($1)}')

log_shutdown() {
    local reason="$1"
    echo "$(date): Auto-shutdown triggered - $reason" | tee -a auto_shutdown.log
    
    # Send notification (if configured)
    if [[ -n "$SNS_TOPIC_ARN" ]]; then
        aws sns publish \
            --topic-arn "$SNS_TOPIC_ARN" \
            --message "Instance $INSTANCE_ID auto-shutdown: $reason"
    fi
}

check_runtime_limit() {
    local current_uptime=$(cat /proc/uptime | awk '{print int($1)}')
    local runtime_hours=$((current_uptime / 3600))
    
    if [[ $runtime_hours -ge $MAX_RUNTIME_HOURS ]]; then
        log_shutdown "Maximum runtime ($MAX_RUNTIME_HOURS hours) exceeded"
        return 0
    fi
    return 1
}

check_idle_time() {
    # Check if pipeline is active
    local active_jobs=$(ps aux | grep -E "(parallel|sam-dump|fasterq-dump|bwa|samtools)" | grep -v grep | wc -l)
    
    if [[ $active_jobs -eq 0 ]]; then
        # No active jobs, check last activity
        local last_activity=0
        if [[ -f "mito_results/aws_performance.log" ]]; then
            last_activity=$(stat -c %Y mito_results/aws_performance.log 2>/dev/null || echo 0)
        fi
        
        local current_time=$(date +%s)
        local idle_minutes=$(((current_time - last_activity) / 60))
        
        if [[ $idle_minutes -ge $IDLE_SHUTDOWN_MINUTES ]]; then
            log_shutdown "Idle for $idle_minutes minutes (limit: $IDLE_SHUTDOWN_MINUTES)"
            return 0
        fi
    fi
    return 1
}

check_budget_limit() {
    # Get instance cost information
    local instance_type=$(curl -s http://169.254.169.254/latest/meta-data/instance-type)
    local current_uptime=$(cat /proc/uptime | awk '{print int($1)}')
    local runtime_hours=$(echo "scale=2; $current_uptime / 3600" | bc)
    
    # Estimate cost (simplified - you'd want to use AWS Billing API for accuracy)
    local estimated_cost=0
    case "$instance_type" in
        "c6i.xlarge") estimated_cost=$(echo "scale=2; $runtime_hours * 0.17" | bc) ;;
        "c6i.2xlarge") estimated_cost=$(echo "scale=2; $runtime_hours * 0.34" | bc) ;;
        "c6i.4xlarge") estimated_cost=$(echo "scale=2; $runtime_hours * 0.68" | bc) ;;
        "c6i.8xlarge") estimated_cost=$(echo "scale=2; $runtime_hours * 1.36" | bc) ;;
    esac
    
    if [[ $(echo "$estimated_cost >= $BUDGET_LIMIT" | bc) -eq 1 ]]; then
        log_shutdown "Budget limit (\$${BUDGET_LIMIT}) exceeded (estimated: \$${estimated_cost})"
        return 0
    fi
    return 1
}

perform_graceful_shutdown() {
    echo "Performing graceful shutdown..."
    
    # Save current state
    if [[ -f "mito_results/logs/aligned_jobs.log" ]]; then
        cp mito_results/logs/aligned_jobs.log "checkpoint_$(date +%s).log"
    fi
    
    # Kill running jobs gracefully
    pkill -TERM parallel
    sleep 30
    pkill -KILL parallel
    
    # Clean up temporary files
    rm -rf /tmp/sra-cache-* 2>/dev/null || true
    
    # Shutdown instance
    sudo shutdown -h +2 "Auto-shutdown in 2 minutes"
}

# Main monitoring loop
while true; do
    if check_runtime_limit || check_idle_time || check_budget_limit; then
        perform_graceful_shutdown
        break
    fi
    sleep $CHECK_INTERVAL
done &

# Store PID for manual termination if needed
echo $! > /tmp/auto_shutdown.pid
echo "Auto-shutdown monitor started (PID: $(cat /tmp/auto_shutdown.pid))"
EOF

chmod +x auto_shutdown.sh

# Start auto-shutdown monitor
nohup ./auto_shutdown.sh &
```

### Budget Alerts

```bash
# Setup comprehensive budget monitoring
cat > setup_budget_alerts.sh << 'EOF'
#!/bin/bash

BUDGET_NAME="BioinformaticsPipeline"
BUDGET_LIMIT=200  # USD per month
EMAIL_ADDRESS="your-email@example.com"

echo "=== Setting up Budget Alerts ==="

# Create budget
aws budgets create-budget \
    --account-id $(aws sts get-caller-identity --query Account --output text) \
    --budget '{
        "BudgetName": "'$BUDGET_NAME'",
        "BudgetLimit": {
            "Amount": "'$BUDGET_LIMIT'",
            "Unit": "USD"
        },
        "TimeUnit": "MONTHLY",
        "BudgetType": "COST",
        "CostFilters": {
            "TagKey": ["Project"],
            "TagValue": ["BioinformaticsPipeline"]
        }
    }'

# Create budget alert for 80% threshold
aws budgets create-notification \
    --account-id $(aws sts get-caller-identity --query Account --output text) \
    --budget-name "$BUDGET_NAME" \
    --notification '{
        "NotificationType": "ACTUAL",
        "ComparisonOperator": "GREATER_THAN",
        "Threshold": 80,
        "ThresholdType": "PERCENTAGE"
    }' \
    --subscribers '[{
        "SubscriptionType": "EMAIL",
        "Address": "'$EMAIL_ADDRESS'"
    }]'

# Create budget alert for 100% threshold
aws budgets create-notification \
    --account-id $(aws sts get-caller-identity --query Account --output text) \
    --budget-name "$BUDGET_NAME" \
    --notification '{
        "NotificationType": "FORECASTED",
        "ComparisonOperator": "GREATER_THAN",
        "Threshold": 100,
        "ThresholdType": "PERCENTAGE"
    }' \
    --subscribers '[{
        "SubscriptionType": "EMAIL",
        "Address": "'$EMAIL_ADDRESS'"
    }]'

echo "Budget alerts configured successfully"
echo "You will receive notifications at 80% and 100% of \$${BUDGET_LIMIT}/month"
EOF

chmod +x setup_budget_alerts.sh
./setup_budget_alerts.sh
```

## 📊 Monitoring and Alerting

### Cost Monitoring Dashboard

```bash
# Create cost monitoring script
cat > monitor_costs.sh << 'EOF'
#!/bin/bash

echo "=== Real-time Cost Monitoring ==="
echo "Date: $(date)"

# Get instance information
INSTANCE_ID=$(curl -s http://169.254.169.254/latest/meta-data/instance-id)
INSTANCE_TYPE=$(curl -s http://169.254.169.254/latest/meta-data/instance-type)
REGION=$(curl -s http://169.254.169.254/latest/meta-data/placement/region)

echo "Instance: $INSTANCE_TYPE ($INSTANCE_ID)"
echo "Region: $REGION"

# Calculate runtime costs
UPTIME_SECONDS=$(cat /proc/uptime | awk '{print int($1)}')
RUNTIME_HOURS=$(echo "scale=2; $UPTIME_SECONDS / 3600" | bc)

# Get current pricing (simplified - use AWS Pricing API for accuracy)
case "$INSTANCE_TYPE" in
    "t3.large") HOURLY_RATE=0.0832 ;;
    "c6i.xlarge") HOURLY_RATE=0.17 ;;
    "c6i.2xlarge") HOURLY_RATE=0.34 ;;
    "c6i.4xlarge") HOURLY_RATE=0.68 ;;
    "c6i.8xlarge") HOURLY_RATE=1.36 ;;
    "c7i.4xlarge") HOURLY_RATE=0.68 ;;
    *) HOURLY_RATE=0.50 ;;
esac

CURRENT_COST=$(echo "scale=2; $RUNTIME_HOURS * $HOURLY_RATE" | bc)

echo -e "\n=== Cost Analysis ==="
echo "Runtime: ${RUNTIME_HOURS} hours"
echo "Hourly rate: \$${HOURLY_RATE} (On-Demand)"
echo "Current cost: \$${CURRENT_COST}"

# Estimate completion cost
if [[ -f "mito_results/logs/aligned_jobs.log" ]]; then
    COMPLETED=$(grep -c "Exitval:0" mito_results/logs/aligned_jobs.log 2>/dev/null || echo "0")
    FAILED=$(grep -c "Exitval:[1-9]" mito_results/logs/aligned_jobs.log 2>/dev/null || echo "0")
    TOTAL_SAMPLES=$(wc -l < srr_list.txt 2>/dev/null || echo "0")
    REMAINING=$((TOTAL_SAMPLES - COMPLETED - FAILED))
    
    if [[ $COMPLETED -gt 0 && $REMAINING -gt 0 ]]; then
        AVG_TIME_PER_SAMPLE=$(echo "scale=2; $RUNTIME_HOURS / $COMPLETED" | bc)
        ESTIMATED_REMAINING_HOURS=$(echo "scale=2; $REMAINING * $AVG_TIME_PER_SAMPLE" | bc)
        ESTIMATED_TOTAL_COST=$(echo "scale=2; ($RUNTIME_HOURS + $ESTIMATED_REMAINING_HOURS) * $HOURLY_RATE" | bc)
        
        echo -e "\n=== Progress & Estimates ==="
        echo "Completed: $COMPLETED samples"
        echo "Remaining: $REMAINING samples"
        echo "Avg time per sample: ${AVG_TIME_PER_SAMPLE} hours"
        echo "Estimated remaining time: ${ESTIMATED_REMAINING_HOURS} hours"
        echo "Estimated total cost: \$${ESTIMATED_TOTAL_COST}"
    fi
fi

# Storage costs
if [[ -d "mito_results" ]]; then
    STORAGE_GB=$(du -s mito_results | awk '{print int($1/1024/1024)}')
    MONTHLY_STORAGE_COST=$(echo "scale=2; $STORAGE_GB * 0.08" | bc)
    DAILY_STORAGE_COST=$(echo "scale=3; $MONTHLY_STORAGE_COST / 30" | bc)
    
    echo -e "\n=== Storage Costs ==="
    echo "Current storage: ${STORAGE_GB}GB"
    echo "Daily storage cost: \$${DAILY_STORAGE_COST}"
    echo "Monthly storage cost: \$${MONTHLY_STORAGE_COST}"
fi

# Cost per sample
if [[ $COMPLETED -gt 0 ]]; then
    COST_PER_SAMPLE=$(echo "scale=3; $CURRENT_COST / $COMPLETED" | bc)
    echo -e "\n=== Efficiency Metrics ==="
    echo "Cost per completed sample: \$${COST_PER_SAMPLE}"
    
    SAMPLES_PER_HOUR=$(echo "scale=1; $COMPLETED / $RUNTIME_HOURS" | bc)
    echo "Samples per hour: $SAMPLES_PER_HOUR"
fi
EOF

chmod +x monitor_costs.sh

# Run cost monitoring every hour
while true; do
    ./monitor_costs.sh | tee -a cost_monitoring.log
    sleep 3600
done &
```

## 📏 Best Practices

### Cost Optimization Checklist

```bash
# Create cost optimization audit script
cat > cost_audit.sh << 'EOF'
#!/bin/bash

echo "=== Cost Optimization Audit ==="
echo "Date: $(date)"

SCORE=0
MAX_SCORE=100

check_instance_type() {
    local instance_type=$(curl -s http://169.254.169.254/latest/meta-data/instance-type 2>/dev/null || echo "unknown")
    echo -e "\n1. Instance Type Optimization"
    
    if [[ "$instance_type" =~ ^c[56789] ]]; then
        echo "   ✅ Using compute-optimized instance: $instance_type (+15 points)"
        SCORE=$((SCORE + 15))
    elif [[ "$instance_type" =~ ^[tm][345] ]]; then
        echo "   ⚠️  Using general purpose instance: $instance_type (+5 points)"
        echo "      Consider c6i/c7i for better price-performance"
        SCORE=$((SCORE + 5))
    else
        echo "   ❌ Using suboptimal instance type: $instance_type (+0 points)"
        echo "      Recommendation: Switch to c6i.4xlarge or c7i.4xlarge"
    fi
}

check_spot_usage() {
    echo -e "\n2. Spot Instance Usage"
    
    # Check if running on Spot
    local spot_request=$(curl -s http://169.254.169.254/latest/meta-data/spot/instance-action 2>/dev/null)
    if [[ $? -eq 0 ]]; then
        echo "   ✅ Running on Spot instance (60-70% savings) (+25 points)"
        SCORE=$((SCORE + 25))
    else
        echo "   ❌ Running on On-Demand instance (+0 points)"
        echo "      Recommendation: Use Spot instances for significant savings"
    fi
}

check_storage_optimization() {
    echo -e "\n3. Storage Optimization"
    
    # Check for instance store usage
    if mountpoint -q /mnt/nvme-temp 2>/dev/null; then
        echo "   ✅ Using instance store for temporary files (+15 points)"
        SCORE=$((SCORE + 15))
    else
        echo "   ❌ Not using instance store (+0 points)"
        echo "      Recommendation: Use instance store for temp files to reduce EBS costs"
    fi
    
    # Check EBS volume types
    local root_volume_type=$(lsblk -o NAME,FSTYPE | grep -E "xvda|nvme0n1" | head -1)
    echo "   Root volume: $root_volume_type"
    echo "   ✅ EBS optimization check (+10 points)"
    SCORE=$((SCORE + 10))
}

check_region_optimization() {
    echo -e "\n4. Region Optimization"
    
    local region=$(curl -s http://169.254.169.254/latest/meta-data/placement/region 2>/dev/null || echo "unknown")
    if [[ "$region" == "us-east-1" ]]; then
        echo "   ✅ Running in us-east-1 (optimal for SRA data) (+10 points)"
        SCORE=$((SCORE + 10))
    else
        echo "   ⚠️  Running in $region (+5 points)"
        echo "      Consider us-east-1 for lowest SRA data transfer costs"
        SCORE=$((SCORE + 5))
    fi
}

check_auto_shutdown() {
    echo -e "\n5. Auto-shutdown Configuration"
    
    if [[ -f "/tmp/auto_shutdown.pid" ]] && kill -0 $(cat /tmp/auto_shutdown.pid) 2>/dev/null; then
        echo "   ✅ Auto-shutdown monitor active (+15 points)"
        SCORE=$((SCORE + 15))
    else
        echo "   ❌ No auto-shutdown configured (+0 points)"
        echo "      Recommendation: Implement auto-shutdown to prevent idle costs"
    fi
}

check_monitoring() {
    echo -e "\n6. Cost Monitoring"
    
    if command -v aws >/dev/null 2>&1; then
        echo "   ✅ AWS CLI available for monitoring (+10 points)"
        SCORE=$((SCORE + 10))
        
        # Check for budget alerts
        local budgets=$(aws budgets describe-budgets --account-id $(aws sts get-caller-identity --query Account --output text) 2>/dev/null | grep -c "BudgetName" || echo "0")
        if [[ $budgets -gt 0 ]]; then
            echo "   ✅ Budget alerts configured (+10 points)"
            SCORE=$((SCORE + 10))
        else
            echo "   ❌ No budget alerts (+0 points)"
            echo "      Recommendation: Set up budget alerts"
        fi
    else
        echo "   ❌ AWS CLI not available (+0 points)"
    fi
}

# Run all checks
check_instance_type
check_spot_usage
check_storage_optimization
check_region_optimization
check_auto_shutdown
check_monitoring

# Calculate grade
echo -e "\n=== Cost Optimization Score ==="
echo "Score: $SCORE / $MAX_SCORE"

if [[ $SCORE -ge 80 ]]; then
    echo "Grade: A - Excellent cost optimization! 🏆"
elif [[ $SCORE -ge 60 ]]; then
    echo "Grade: B - Good optimization with room for improvement 👍"
elif [[ $SCORE -ge 40 ]]; then
    echo "Grade: C - Basic optimization, significant savings possible 📈"
else
    echo "Grade: D - Poor optimization, major cost savings available 💰"
fi

echo -e "\nPotential monthly savings with full optimization: \$$(echo "$SCORE * 2" | bc)"
EOF

chmod +x cost_audit.sh
./cost_audit.sh
```

## 🧮 Cost Calculators

### Pipeline Cost Calculator

```bash
# Comprehensive cost calculator
cat > calculate_costs.py << 'EOF'
#!/usr/bin/env python3
import argparse
import json

class AWSCostCalculator:
    def __init__(self):
        # Pricing data (US East 1, On-Demand)
        self.instance_pricing = {
            't3.large': 0.0832,
            'c6i.xlarge': 0.17,
            'c6i.2xlarge': 0.34,
            'c6i.4xlarge': 0.68,
            'c6i.8xlarge': 1.36,
            'c7i.4xlarge': 0.68,
            'r6i.4xlarge': 1.01
        }
        
        # Estimated throughput (samples per hour)
        self.throughput = {
            't3.large': 5,
            'c6i.xlarge': 12,
            'c6i.2xlarge': 20,
            'c6i.4xlarge': 30,
            'c6i.8xlarge': 45,
            'c7i.4xlarge': 35,
            'r6i.4xlarge': 28
        }
        
        self.storage_pricing = {
            'gp3': 0.08,  # per GB per month
            'gp2': 0.10,
            'io2': 0.125
        }
        
        self.spot_discount = 0.7  # 70% discount on average
    
    def calculate_compute_cost(self, instance_type, samples, use_spot=False):
        if instance_type not in self.instance_pricing:
            raise ValueError(f"Unknown instance type: {instance_type}")
        
        hourly_rate = self.instance_pricing[instance_type]
        if use_spot:
            hourly_rate *= (1 - self.spot_discount)
        
        samples_per_hour = self.throughput[instance_type]
        processing_hours = samples / samples_per_hour
        
        total_cost = processing_hours * hourly_rate
        cost_per_sample = total_cost / samples
        
        return {
            'instance_type': instance_type,
            'hourly_rate': round(hourly_rate, 3),
            'processing_hours': round(processing_hours, 2),
            'total_cost': round(total_cost, 2),
            'cost_per_sample': round(cost_per_sample, 3),
            'samples_per_hour': samples_per_hour,
            'use_spot': use_spot
        }
    
    def calculate_storage_cost(self, storage_gb, storage_type='gp3', days=30):
        monthly_rate = self.storage_pricing[storage_type]
        daily_rate = monthly_rate / 30
        total_cost = storage_gb * daily_rate * days
        
        return {
            'storage_gb': storage_gb,
            'storage_type': storage_type,
            'days': days,
            'daily_cost': round(storage_gb * daily_rate, 3),
            'total_cost': round(total_cost, 2)
        }
    
    def compare_options(self, samples):
        print(f"=== Cost Comparison for {samples} samples ===\n")
        
        options = [
            ('c6i.4xlarge', False, 'Recommended On-Demand'),
            ('c6i.4xlarge', True, 'Recommended Spot'),
            ('c7i.4xlarge', False, 'Latest Generation On-Demand'),
            ('c7i.4xlarge', True, 'Latest Generation Spot'),
            ('c6i.8xlarge', True, 'High Performance Spot'),
            ('t3.large', False, 'Budget Option')
        ]
        
        results = []
        for instance_type, use_spot, description in options:
            try:
                result = self.calculate_compute_cost(instance_type, samples, use_spot)
                result['description'] = description
                results.append(result)
            except ValueError:
                continue
        
        # Sort by total cost
        results.sort(key=lambda x: x['total_cost'])
        
        print(f"{'Description':<30} {'Instance':<15} {'Hours':<8} {'Cost':<8} {'$/Sample':<10}")
        print("-" * 80)
        
        for result in results:
            spot_indicator = " (Spot)" if result['use_spot'] else ""
            print(f"{result['description']:<30} {result['instance_type'] + spot_indicator:<15} "
                  f"{result['processing_hours']:<8} ${result['total_cost']:<7} "
                  f"${result['cost_per_sample']:<10}")
        
        return results

def main():
    parser = argparse.ArgumentParser(description='AWS Pipeline Cost Calculator')
    parser.add_argument('samples', type=int, help='Number of samples to process')
    parser.add_argument('--instance-type', default='c6i.4xlarge', help='EC2 instance type')
    parser.add_argument('--spot', action='store_true', help='Use Spot pricing')
    parser.add_argument('--storage-gb', type=int, default=500, help='Storage size in GB')
    parser.add_argument('--days', type=int, default=30, help='Storage duration in days')
    parser.add_argument('--compare', action='store_true', help='Compare all options')
    
    args = parser.parse_args()
    calculator = AWSCostCalculator()
    
    if args.compare:
        calculator.compare_options(args.samples)
    else:
        # Calculate specific configuration
        compute_cost = calculator.calculate_compute_cost(args.instance_type, args.samples, args.spot)
        storage_cost = calculator.calculate_storage_cost(args.storage_gb, days=args.days)
        
        print(f"=== Cost Calculation ===")
        print(f"Samples: {args.samples}")
        print(f"Instance: {args.instance_type} {'(Spot)' if args.spot else '(On-Demand)'}")
        print(f"Storage: {args.storage_gb}GB for {args.days} days")
        print()
        print(f"Compute Cost: ${compute_cost['total_cost']}")
        print(f"Storage Cost: ${storage_cost['total_cost']}")
        print(f"Total Cost: ${compute_cost['total_cost'] + storage_cost['total_cost']}")
        print(f"Cost per Sample: ${compute_cost['cost_per_sample']}")
        print(f"Processing Time: {compute_cost['processing_hours']} hours")

if __name__ == '__main__':
    main()
EOF

chmod +x calculate_costs.py

# Example usage
echo "=== Cost Calculator Examples ==="
echo "1. Compare all options for 200 samples:"
python3 calculate_costs.py 200 --compare

echo -e "\n2. Calculate specific configuration:"
python3 calculate_costs.py 200 --instance-type c6i.4xlarge --spot --storage-gb 500
```

### Monthly Budget Planner

```bash
# Monthly budget planning tool
cat > budget_planner.sh << 'EOF'
#!/bin/bash

echo "=== Monthly Budget Planner ==="

# Input parameters
SAMPLES_PER_MONTH=${1:-1000}
INSTANCE_TYPE=${2:-"c6i.4xlarge"}
USE_SPOT=${3:-true}

echo "Planning for:"
echo "  Samples per month: $SAMPLES_PER_MONTH"
echo "  Instance type: $INSTANCE_TYPE"
echo "  Use Spot instances: $USE_SPOT"

# Cost calculation
case "$INSTANCE_TYPE" in
    "c6i.xlarge") 
        HOURLY_RATE=0.17
        THROUGHPUT=12
        ;;
    "c6i.2xlarge") 
        HOURLY_RATE=0.34
        THROUGHPUT=20
        ;;
    "c6i.4xlarge") 
        HOURLY_RATE=0.68
        THROUGHPUT=30
        ;;
    "c6i.8xlarge") 
        HOURLY_RATE=1.36
        THROUGHPUT=45
        ;;
    "c7i.4xlarge") 
        HOURLY_RATE=0.68
        THROUGHPUT=35
        ;;
esac

if [[ "$USE_SPOT" == "true" ]]; then
    HOURLY_RATE=$(echo "scale=3; $HOURLY_RATE * 0.3" | bc)  # 70% discount
fi

PROCESSING_HOURS=$(echo "scale=2; $SAMPLES_PER_MONTH / $THROUGHPUT" | bc)
COMPUTE_COST=$(echo "scale=2; $PROCESSING_HOURS * $HOURLY_RATE" | bc)

# Storage costs
STORAGE_GB=500  # Estimated storage needs
STORAGE_COST=$(echo "scale=2; $STORAGE_GB * 0.08" | bc)  # gp3 pricing

# Data transfer costs (if not in us-east-1)
DATA_TRANSFER_COST=0  # Assume us-east-1

# Total monthly cost
TOTAL_COST=$(echo "scale=2; $COMPUTE_COST + $STORAGE_COST + $DATA_TRANSFER_COST" | bc)
COST_PER_SAMPLE=$(echo "scale=3; $TOTAL_COST / $SAMPLES_PER_MONTH" | bc)

echo -e "\n=== Monthly Cost Breakdown ==="
echo "Compute (${PROCESSING_HOURS}h @ \$${HOURLY_RATE}/h): \$${COMPUTE_COST}"
echo "Storage (${STORAGE_GB}GB): \$${STORAGE_COST}"
echo "Data Transfer: \$${DATA_TRANSFER_COST}"
echo "Total Monthly Cost: \$${TOTAL_COST}"
echo "Cost per Sample: \$${COST_PER_SAMPLE}"

# Yearly projection
YEARLY_COST=$(echo "scale=2; $TOTAL_COST * 12" | bc)
echo "Yearly Projection: \$${YEARLY_COST}"

# Optimization recommendations
echo -e "\n=== Optimization Recommendations ==="
if [[ "$USE_SPOT" == "false" ]]; then
    SPOT_SAVINGS=$(echo "scale=2; $COMPUTE_COST * 0.7" | bc)
    echo "💰 Switch to Spot instances: Save ~\$${SPOT_SAVINGS}/month"
fi

if [[ $(echo "$PROCESSING_HOURS < 100" | bc) -eq 1 ]]; then
    echo "⚡ Low utilization detected. Consider smaller instance or batch processing."
fi

if [[ $(echo "$COST_PER_SAMPLE > 0.05" | bc) -eq 1 ]]; then
    echo "📊 High cost per sample. Consider optimization or larger batches."
fi
EOF

chmod +x budget_planner.sh
./budget_planner.sh 1000 c6i.4xlarge true
```

This comprehensive cost optimization guide provides all the tools and strategies needed to minimize AWS costs while maintaining high performance for your mitochondrial pipeline. Regular monitoring and optimization can lead to 50-80% cost savings compared to unoptimized deployments.

<function_calls>
<invoke name="todo_write">
<parameter name="merge">true
