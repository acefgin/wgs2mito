# Docker Deployment Guide for Mitochondrial Pipeline

Complete guide for containerizing and deploying the AWS-optimized mitochondrial pipeline using Docker, Docker Compose, and AWS container services.

## 📋 Table of Contents

- [Overview](#overview)
- [Quick Start](#quick-start)
- [Local Development](#local-development)
- [AWS Container Services](#aws-container-services)
- [Production Deployment](#production-deployment)
- [Monitoring and Logging](#monitoring-and-logging)
- [Troubleshooting](#troubleshooting)
- [Best Practices](#best-practices)

## 🌟 Overview

The containerized mitochondrial pipeline provides:

- **Reproducible Environment**: Identical execution across different systems
- **Easy Deployment**: Single command deployment on any Docker-enabled system
- **AWS Integration**: Native support for ECS, Fargate, and Batch
- **Scalability**: Horizontal scaling with multiple worker containers
- **Monitoring**: Built-in performance monitoring and health checks
- **Portability**: Run locally, on EC2, ECS, or Kubernetes

### Container Features

- ✅ **Multi-stage builds** for optimized image size
- ✅ **AWS tools pre-installed** (CLI, CloudWatch agent)
- ✅ **Bioinformatics tools** (samtools, bcftools, BWA, minimap2, SRA tools)
- ✅ **Parallel processing** with GNU Parallel
- ✅ **Health checks** and monitoring
- ✅ **Configurable resources** via environment variables

## 🚀 Quick Start

### Prerequisites

```bash
# Install Docker
curl -fsSL https://get.docker.com -o get-docker.sh
sudo sh get-docker.sh

# Install Docker Compose
sudo apt-get install docker-compose

# Verify installation
docker --version
docker-compose --version
```

### Build and Run

```bash
# 1. Clone the repository
git clone https://github.com/cxl-garage/thylacine-wgs2mito_pipeline
cd thylacine-wgs2mito_pipeline

# 2. Build the container
cd deployment
docker build -f docker/Dockerfile -t mito-pipeline-aws .

# 3. Prepare your data
mkdir -p data results
echo "SRR13735263" > data/srr_list.txt

# 4. Run the pipeline (reference genome is already in ../reference/)
docker run --rm \
  -v $(pwd)/data:/data:ro \
  -v $(pwd)/results:/pipeline/results:rw \
  -v $(pwd)/../reference:/pipeline/reference:ro \
  -e AWS_ACCESS_KEY_ID="your_key" \
  -e AWS_SECRET_ACCESS_KEY="your_secret" \
  mito-pipeline-aws process /data/srr_list.txt
```

## 🛠️ Local Development

### Development Setup

```bash
# Use docker-compose for development
docker-compose up mito-pipeline

# Interactive development
docker-compose run --rm mito-pipeline interactive

# Run specific commands
docker-compose run --rm mito-pipeline benchmark
docker-compose run --rm mito-pipeline process-single SRR13735263
```

### Development Docker Compose

```yaml
# docker-compose.dev.yml
services:
  mito-pipeline:
    build:
      context: ..
      dockerfile: docker/Dockerfile
    volumes:
      - ./data:/data:ro                   # SRR lists and input data
      - ./results:/pipeline/results:rw
      - ../../reference:/pipeline/reference:ro # Reference genomes from project root
      - ./scripts:/pipeline/scripts:rw   # Live script editing
    environment:
      - PARALLEL_JOBS=2
      - THREADS_PER_JOB=2
    command: ["interactive"]
```

### Testing the Container

```bash
# Run comprehensive tests
docker run --rm mito-pipeline-aws benchmark

# Test specific functionality
docker run --rm mito-pipeline-aws help

# Test with sample data (using existing reference genome)
mkdir -p test-data test-results
echo "SRR13735263" > test-data/srr_list.txt

docker run --rm \
  -v $(pwd)/test-data:/data:ro \
  -v $(pwd)/test-results:/pipeline/results:rw \
  -v $(pwd)/../reference:/pipeline/reference:ro \
  mito-pipeline-aws process-single SRR13735263
```

## ☁️ AWS Container Services

### AWS ECR (Elastic Container Registry)

#### Setup ECR Repository

```bash
# Create ECR repository
aws ecr create-repository \
  --repository-name mito-pipeline-aws \
  --region us-east-1

# Build and push using provided script
./deploy-scripts/build-and-push.sh

# Or manually
aws ecr get-login-password --region us-east-1 | \
  docker login --username AWS --password-stdin \
  123456789012.dkr.ecr.us-east-1.amazonaws.com

# Build from deployment directory
cd deployment
docker build -f docker/Dockerfile -t mito-pipeline-aws .
docker tag mito-pipeline-aws:latest \
  123456789012.dkr.ecr.us-east-1.amazonaws.com/mito-pipeline-aws:latest
docker push 123456789012.dkr.ecr.us-east-1.amazonaws.com/mito-pipeline-aws:latest
```

### AWS ECS (Elastic Container Service)

#### Fargate Deployment

```bash
# 1. Register task definition
aws ecs register-task-definition \
  --cli-input-json file://aws-ecs-task-definition.json

# 2. Create ECS cluster
aws ecs create-cluster --cluster-name mito-pipeline-cluster

# 3. Create service
aws ecs create-service \
  --cluster mito-pipeline-cluster \
  --service-name mito-pipeline-service \
  --task-definition mito-pipeline-task:1 \
  --desired-count 1 \
  --launch-type FARGATE \
  --network-configuration "awsvpcConfiguration={subnets=[subnet-12345678],securityGroups=[sg-12345678],assignPublicIp=ENABLED}"
```

#### ECS Task with EFS Storage

```json
{
  "volumes": [
    {
      "name": "efs-data",
      "efsVolumeConfiguration": {
        "fileSystemId": "fs-12345678",
        "rootDirectory": "/data",
        "transitEncryption": "ENABLED"
      }
    }
  ]
}
```

### AWS Batch

#### Batch Job Definition

```bash
# Register job definition
aws batch register-job-definition \
  --cli-input-json file://aws-batch-job-definition.json

# Submit job
aws batch submit-job \
  --job-name mito-pipeline-job-$(date +%s) \
  --job-queue mito-pipeline-queue \
  --job-definition mito-pipeline-batch-job \
  --parameters srr_list="/data/srr_list.txt"
```

#### Batch Array Jobs for Parallel Processing

```bash
# Submit array job for multiple SRRs
aws batch submit-job \
  --job-name mito-pipeline-array-job \
  --job-queue mito-pipeline-queue \
  --job-definition mito-pipeline-batch-job \
  --array-properties size=10 \
  --parameters srr_index="\${AWS_BATCH_JOB_ARRAY_INDEX}"
```

## 🏭 Production Deployment

### High-Performance Configuration

```yaml
# docker-compose.production.yml
version: '3.8'
services:
  mito-pipeline:
    image: 123456789012.dkr.ecr.us-east-1.amazonaws.com/mito-pipeline-aws:latest
    deploy:
      resources:
        limits:
          cpus: '16.0'
          memory: 32G
        reservations:
          cpus: '8.0'
          memory: 16G
    environment:
      - PARALLEL_JOBS=8
      - THREADS_PER_JOB=2
      - AWS_DEFAULT_REGION=us-east-1
      - ENABLE_MONITORING=true
      - S3_BACKUP_BUCKET=my-pipeline-results
    volumes:
      - /data/sra:/data:ro
      - /results:/pipeline/results:rw
      - /tmp:/tmp:rw
```

### Multi-Container Distributed Processing

```bash
# Split SRR list for distributed processing
split -l 100 large_srr_list.txt data/worker-
mv data/worker-aa data/worker-1-srr-list.txt
mv data/worker-ab data/worker-2-srr-list.txt

# Deploy with distributed profile
docker-compose --profile distributed up -d
```

### Auto-scaling with ECS Service

```bash
# Create auto-scaling target
aws application-autoscaling register-scalable-target \
  --service-namespace ecs \
  --resource-id service/mito-pipeline-cluster/mito-pipeline-service \
  --scalable-dimension ecs:service:DesiredCount \
  --min-capacity 1 \
  --max-capacity 10

# Create scaling policy
aws application-autoscaling put-scaling-policy \
  --service-namespace ecs \
  --resource-id service/mito-pipeline-cluster/mito-pipeline-service \
  --scalable-dimension ecs:service:DesiredCount \
  --policy-name mito-pipeline-cpu-scaling \
  --policy-type TargetTrackingScaling \
  --target-tracking-scaling-policy-configuration '{
    "TargetValue": 70.0,
    "PredefinedMetricSpecification": {
      "PredefinedMetricType": "ECSServiceAverageCPUUtilization"
    }
  }'
```

## 📊 Monitoring and Logging

### CloudWatch Integration

The container automatically sends metrics to CloudWatch when AWS credentials are available:

```bash
# View logs
aws logs tail /aws/ecs/mito-pipeline --follow

# View metrics
aws cloudwatch get-metric-statistics \
  --namespace ECS/MitoPipeline \
  --metric-name CPUUtilization \
  --start-time $(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%S) \
  --end-time $(date -u +%Y-%m-%dT%H:%M:%S) \
  --period 300 \
  --statistics Average
```

### Container Monitoring

```bash
# Real-time monitoring
docker exec -it mito-pipeline-main /pipeline/scripts/monitor_container.sh

# Get metrics via API
curl http://localhost:8080/metrics

# View logs
docker logs -f mito-pipeline-main
```

### Monitoring Dashboard

```yaml
# Add monitoring service to docker-compose
version: '3.8'
services:
  monitoring:
    image: grafana/grafana:latest
    ports:
      - "3000:3000"
    environment:
      - GF_SECURITY_ADMIN_PASSWORD=admin
    volumes:
      - ./monitoring/grafana:/var/lib/grafana
      - ./monitoring/dashboards:/etc/grafana/provisioning/dashboards
```

## 🔧 Troubleshooting

### Common Issues

#### 1. Container Won't Start

```bash
# Check container logs
docker logs mito-pipeline-main

# Check health status
docker inspect mito-pipeline-main | grep Health -A 10

# Run diagnostic
docker run --rm mito-pipeline-aws benchmark
```

#### 2. Reference Genome Not Found Error

**Error**: `Failed to open the file reference_mt.fasta : No such file or directory`

**Solution**: Ensure the reference genome is mounted correctly:

```bash
# Verify the reference genome exists in the project
ls -la ../../reference/reference_mt.fasta

# Check file content
head ../../reference/reference_mt.fasta

# Run with correct volume mapping (from deployment/docker/ directory)
docker run --rm \
  -v $(pwd)/data:/data:ro \
  -v $(pwd)/results:/pipeline/results:rw \
  -v $(pwd)/../../reference:/pipeline/reference:ro \
  mito-pipeline-aws process-single SRR13735263
```

**For docker-compose users**: The docker-compose.yml automatically mounts the reference folder. Make sure your directory structure is:
```
project-root/
├── reference/
│   ├── reference_mt.fasta
│   └── reference_mt.fasta.fai
└── deployment/docker/
    ├── docker-compose.yml
    ├── data/
    │   └── srr_list.txt
    └── results/
```

#### 3. AWS Credentials Issues

```bash
# Test AWS access
docker run --rm \
  -e AWS_ACCESS_KEY_ID="$AWS_ACCESS_KEY_ID" \
  -e AWS_SECRET_ACCESS_KEY="$AWS_SECRET_ACCESS_KEY" \
  mito-pipeline-aws aws sts get-caller-identity

# Use IAM roles for ECS
# Add to task definition:
"taskRoleArn": "arn:aws:iam::123456789012:role/MitoPipelineTaskRole"
```

#### 4. Memory Issues

```bash
# Check memory usage
docker stats mito-pipeline-main

# Reduce parallel jobs
docker run --rm \
  -e PARALLEL_JOBS=2 \
  -e THREADS_PER_JOB=2 \
  mito-pipeline-aws process /data/srr_list.txt
```

#### 5. Storage Issues

```bash
# Check disk usage
docker exec mito-pipeline-main df -h

# Mount additional storage
docker run --rm \
  -v /large-storage:/pipeline/results \
  mito-pipeline-aws process /data/srr_list.txt
```

### Performance Debugging

```bash
# Container resource analysis
docker run --rm mito-pipeline-aws benchmark

# Network connectivity test
docker run --rm mito-pipeline-aws \
  curl -I https://sra-pub-run-odp.s3.amazonaws.com/

# Tool availability check
docker run --rm mito-pipeline-aws \
  samtools --version
```

### Log Analysis

```bash
# Parse container logs for errors
docker logs mito-pipeline-main 2>&1 | grep ERROR

# Monitor progress
docker exec mito-pipeline-main \
  tail -f /pipeline/results/aws_performance.log

# Export logs
docker logs mito-pipeline-main > pipeline-logs.txt
```

## 📏 Best Practices

### Resource Optimization

```bash
# Right-size containers based on workload
# Small jobs: 2 CPU, 4GB RAM
# Medium jobs: 4 CPU, 8GB RAM  
# Large jobs: 8+ CPU, 16+ GB RAM

# Use resource limits
docker run --cpus="4.0" --memory="8g" mito-pipeline-aws

# Monitor resource usage
docker stats --no-stream
```

### Security Best Practices

```bash
# Use specific image tags
docker pull mito-pipeline-aws:v1.2.3

# Scan images for vulnerabilities
docker scout quickview mito-pipeline-aws

# Use secrets management
# Store sensitive data in AWS Secrets Manager
# Reference in task definition:
"secrets": [
  {
    "name": "S3_BACKUP_BUCKET",
    "valueFrom": "arn:aws:secretsmanager:us-east-1:123456789012:secret:mito-pipeline/s3-bucket"
  }
]
```

### Storage Best Practices

```bash
# Use appropriate volume types
# EFS for shared storage across containers
# EBS for single-container persistent storage
# Instance store for temporary high-performance storage

# Implement data lifecycle
# Backup to S3 after processing
# Clean up temporary files
# Compress old logs
```

### Networking Best Practices

```bash
# Use VPC endpoints for AWS services
# Reduces data transfer costs
# Improves security

# Configure security groups properly
# Allow only necessary ports
# Restrict source IPs when possible
```

### Cost Optimization

```bash
# Use Spot instances for Batch jobs
# Can save 60-70% on compute costs
"bidPercentage": 50

# Right-size containers
# Monitor actual resource usage
# Adjust CPU/memory allocations

# Use multi-stage builds
# Reduces image size
# Faster deployments
```

## 🎯 Advanced Configurations

### Kubernetes Deployment

```yaml
# kubernetes-deployment.yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: mito-pipeline
spec:
  replicas: 3
  selector:
    matchLabels:
      app: mito-pipeline
  template:
    metadata:
      labels:
        app: mito-pipeline
    spec:
      containers:
      - name: mito-pipeline
        image: 123456789012.dkr.ecr.us-east-1.amazonaws.com/mito-pipeline-aws:latest
        resources:
          requests:
            cpu: 2
            memory: 4Gi
          limits:
            cpu: 4
            memory: 8Gi
        env:
        - name: PARALLEL_JOBS
          value: "2"
        - name: AWS_DEFAULT_REGION
          value: "us-east-1"
        volumeMounts:
        - name: data-volume
          mountPath: /data
        - name: results-volume
          mountPath: /pipeline/results
      volumes:
      - name: data-volume
        persistentVolumeClaim:
          claimName: data-pvc
      - name: results-volume
        persistentVolumeClaim:
          claimName: results-pvc
```

### CI/CD Pipeline

```yaml
# .github/workflows/docker-build.yml
name: Build and Deploy Container
on:
  push:
    branches: [main]
    tags: [v*]

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
    - uses: actions/checkout@v3
    
    - name: Configure AWS credentials
      uses: aws-actions/configure-aws-credentials@v2
      with:
        aws-access-key-id: ${{ secrets.AWS_ACCESS_KEY_ID }}
        aws-secret-access-key: ${{ secrets.AWS_SECRET_ACCESS_KEY }}
        aws-region: us-east-1
    
    - name: Build and push
      run: |
        ./deploy-scripts/build-and-push.sh --tag ${{ github.sha }} --cleanup
    
    - name: Deploy to ECS
      run: |
        aws ecs update-service \
          --cluster mito-pipeline-cluster \
          --service mito-pipeline-service \
          --force-new-deployment
```

This comprehensive Docker deployment guide provides everything needed to containerize and deploy your mitochondrial pipeline efficiently across different environments, from local development to production AWS deployments.

<function_calls>
<invoke name="todo_write">
<parameter name="merge">true
