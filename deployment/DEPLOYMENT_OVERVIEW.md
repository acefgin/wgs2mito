# Deployment Overview

This document provides a high-level overview of all deployment options available for the AWS-optimized mitochondrial sequence extraction pipeline (alignment-free version).

## 🎯 Deployment Options

### 1. 🐳 Docker Container (Local/Development)
**Best for**: Development, testing, small workloads

```bash
cd deployment/docker
docker build -t mito-pipeline-aws .
docker run --rm -v $(pwd)/data:/data mito-pipeline-aws process /data/srr_list.txt
```

**Pros**: Quick setup, reproducible, portable
**Cons**: Limited to single machine resources

### 2. 🔧 Docker Compose (Multi-container)
**Best for**: Local distributed processing, development with monitoring

```bash
cd deployment/docker
docker compose up -d
docker compose --profile distributed up -d  # For worker scaling
```

**Pros**: Multi-container orchestration, monitoring included
**Cons**: Still limited to single machine

### 3. ☁️ AWS ECS Fargate (Production)
**Best for**: Production workloads, auto-scaling, managed infrastructure

```bash
cd deployment
./scripts/deploy-scripts/build-and-push.sh
aws ecs register-task-definition --cli-input-json file://aws/aws-ecs-task-definition.json
```

**Pros**: Fully managed, auto-scaling, high availability
**Cons**: Higher cost for small workloads

### 4. 🚀 AWS Batch (Large-scale)
**Best for**: Massive parallel processing, cost-sensitive workloads

```bash
aws batch register-job-definition --cli-input-json file://aws/aws-batch-job-definition.json
aws batch submit-job --job-name mito-pipeline --job-queue queue --job-definition def
```

**Pros**: Spot instance support (60-70% savings), massive scale
**Cons**: More complex setup, variable availability

### 5. 🖥️ Direct EC2 (Maximum control)
**Best for**: Custom configurations, persistent storage needs

```bash
cd deployment/scripts
./setup_aws_environment.sh
./seqGet_aws.sh srr_list.txt
```

**Pros**: Full control, persistent storage, custom networking
**Cons**: Manual management, higher operational overhead

## 📊 Deployment Comparison

| Deployment Type | Setup Time | Scalability | Cost | Maintenance | Best Use Case |
|----------------|------------|-------------|------|-------------|---------------|
| **Docker Local** | 5 min | Single machine | Free | Low | Development |
| **Docker Compose** | 10 min | Multi-container | Free | Low | Local testing |
| **AWS ECS** | 30 min | Auto-scaling | Medium | Low | Production |
| **AWS Batch** | 20 min | Massive | Low (Spot) | Medium | Large batches |
| **EC2 Direct** | 15 min | Manual | Variable | High | Custom needs |

## 🔄 Migration Path

### Development → Production
1. **Start**: Docker local development
2. **Test**: Docker Compose for multi-container testing
3. **Deploy**: AWS ECS for production
4. **Scale**: AWS Batch for large workloads

### Quick Start → Advanced
1. **Quick**: Use provided scripts and configurations
2. **Customize**: Modify docker-compose.yml for your needs
3. **Optimize**: Use AWS cost optimization guides
4. **Monitor**: Implement performance monitoring

## 🛠️ Required AWS Resources

### Minimal Setup
- **IAM Role**: ECS task execution role
- **ECR Repository**: Container image storage
- **VPC**: Default VPC is sufficient
- **Security Groups**: Allow HTTPS outbound

### Production Setup
- **ECS Cluster**: For container orchestration
- **Application Load Balancer**: For high availability
- **EFS**: Shared storage across containers
- **CloudWatch**: Monitoring and logging
- **Auto Scaling**: For demand-based scaling

### Large-scale Setup
- **Batch Compute Environment**: For parallel processing
- **Spot Fleet**: For cost optimization
- **S3**: For result storage and archival
- **Lambda**: For workflow orchestration

## 📋 Pre-deployment Checklist

### ✅ Prerequisites
- [ ] AWS account with appropriate permissions
- [ ] Docker installed and running
- [ ] AWS CLI configured
- [ ] Reference genome file available
- [ ] SRR list prepared

### ✅ Configuration
- [ ] Review resource limits in configurations
- [ ] Set appropriate environment variables
- [ ] Configure AWS credentials/IAM roles
- [ ] Set up monitoring and alerting
- [ ] Test with small dataset first

### ✅ Security
- [ ] Review IAM permissions (principle of least privilege)
- [ ] Enable VPC endpoints for cost savings
- [ ] Configure security groups properly
- [ ] Use secrets management for sensitive data
- [ ] Enable encryption for storage

## 🚀 Quick Deployment Commands

### Docker Development
```bash
# Build and test
cd deployment/docker
docker build -t mito-pipeline-aws .
docker run --rm mito-pipeline-aws benchmark

# Run pipeline
docker run --rm -v $(pwd)/../../data:/data mito-pipeline-aws process /data/srr_list.txt
```

### AWS Production
```bash
# Setup (one-time)
cd deployment
./scripts/deploy-scripts/build-and-push.sh
aws ecs register-task-definition --cli-input-json file://aws/aws-ecs-task-definition.json

# Deploy
aws ecs create-service \
  --cluster mito-pipeline-cluster \
  --service-name mito-pipeline-service \
  --task-definition mito-pipeline-task:1 \
  --desired-count 1 \
  --launch-type FARGATE
```

### Large-scale Batch
```bash
# Submit batch job
aws batch submit-job \
  --job-name mito-pipeline-batch-$(date +%s) \
  --job-queue mito-pipeline-queue \
  --job-definition mito-pipeline-batch-job \
  --parameters srr_list="/data/large_srr_list.txt"
```

## 📚 Next Steps

1. **Choose your deployment type** based on your needs
2. **Follow the specific guide** in the `docs/` directory
3. **Start with Docker** for development and testing
4. **Move to AWS** for production workloads
5. **Monitor and optimize** using the provided tools

For detailed instructions, see:
- [Docker Deployment Guide](docs/DOCKER_DEPLOYMENT_GUIDE.md)
- [AWS Deployment Guide](docs/AWS_DEPLOYMENT_GUIDE.md)
- [Performance Monitoring](docs/AWS_PERFORMANCE_MONITORING.md)
- [Cost Optimization](docs/AWS_COST_OPTIMIZATION.md)
