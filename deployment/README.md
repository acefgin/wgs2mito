# Deployment Directory

This directory contains all deployment-related files for the AWS-optimized mitochondrial sequence extraction pipeline with both alignment-free and alignment-based processing modes, organized into logical subdirectories for easy navigation and management.

## 📁 Directory Structure

```
deployment/
├── docker/                     # Docker containerization files
│   ├── Dockerfile             # Multi-stage container definition
│   ├── environment.yml        # Conda environment specification
│   ├── docker-compose.yml     # Local/development deployment
│   └── docker-compose.aws.yml # AWS ECS/Fargate deployment
│
├── aws/                        # AWS service configurations
│   ├── aws-ecs-task-definition.json    # ECS Fargate task definition
│   └── aws-batch-job-definition.json   # AWS Batch job definition
│
├── scripts/                    # Deployment and container scripts
│   ├── seqGet_aws.sh          # AWS-optimized pipeline script (alignment-free + alignment modes)
│   ├── upload_to_gdrive.sh    # Standalone Google Drive upload script
│   ├── utilities/             # Utility scripts
│   │   ├── setup_aws_environment.sh # EC2 environment setup
│   │   ├── container_entrypoint.sh # Docker container entrypoint
│   │   ├── monitor_container.sh    # Container monitoring
│   │   ├── benchmark_container.sh  # Container performance testing
│   │   ├── cleanup_uploaded_fasta.sh # FASTA cleanup utility
│   │   ├── storage_optimization.sh # Storage optimization
│   │   ├── test_alignment_mode.sh  # Alignment mode testing
│   │   ├── test_gdrive_integration.sh # Google Drive integration testing
│   │   ├── gdrive_config_example.sh # Google Drive config example
│   │   └── drive_upload_user_device_oauth.py # OAuth helper for Google Drive
│   └── deploy-scripts/         # Build and deployment utilities
│       └── build-and-push.sh  # ECR build and push automation
│
└── docs/                       # Deployment documentation
    ├── AWS_DEPLOYMENT_GUIDE.md        # AWS deployment guide
    ├── AWS_PERFORMANCE_MONITORING.md  # Performance monitoring
    ├── AWS_COST_OPTIMIZATION.md       # Cost optimization strategies
    ├── DOCKER_DEPLOYMENT_GUIDE.md     # Docker containerization guide
    └── google_drive_upload.md         # Google Drive upload documentation
```

## 🚀 Quick Start

### Docker Development
```bash
cd deployment/docker
docker build -t mito-pipeline-aws .
docker compose up
```

### AWS Deployment
```bash
cd deployment
./scripts/deploy-scripts/build-and-push.sh
aws ecs register-task-definition --cli-input-json file://aws/aws-ecs-task-definition.json
```

### Processing Modes
```bash
# Default alignment mode (adaptive, subspecies-aware)
./scripts/seqGet_aws.sh data/accession_lst.txt

# Legacy alignment-free mode (fastest)
ENABLE_ALIGNMENT_MODE=false ./scripts/seqGet_aws.sh data/accession_lst.txt

# Specific subspecies processing
SUBSPECIES_REF=castaneus ./scripts/seqGet_aws.sh data/cas_accession_lst.txt
```

### Google Drive Upload
```bash
# Integrated with main pipeline (prompted at completion)
./scripts/seqGet_aws.sh data/accession_lst.txt

# Standalone upload from previous results
./scripts/upload_to_gdrive.sh /path/to/mito_fasta

# Automated upload (no prompts)
export AUTO_UPLOAD_GDRIVE=true
./scripts/seqGet_aws.sh data/accession_lst.txt
```

### EC2 Setup
```bash
cd deployment/scripts
./setup_aws_environment.sh
```

## 📚 Documentation

- **[AWS Deployment Guide](docs/AWS_DEPLOYMENT_GUIDE.md)** - Complete AWS deployment instructions
- **[Docker Deployment Guide](docs/DOCKER_DEPLOYMENT_GUIDE.md)** - Container deployment and management
- **[Performance Monitoring](docs/AWS_PERFORMANCE_MONITORING.md)** - Monitoring and optimization
- **[Cost Optimization](docs/AWS_COST_OPTIMIZATION.md)** - Cost reduction strategies

## 🔧 Key Components

### Container Images
- **Base**: Micromamba with bioinformatics tools
- **Size**: ~2GB optimized multi-stage build
- **Registry**: AWS ECR compatible

### AWS Services
- **ECS Fargate**: Managed container orchestration
- **AWS Batch**: Large-scale parallel processing
- **CloudWatch**: Monitoring and logging
- **EFS**: Shared storage for data and results

### Deployment Options
- **Local Development**: Docker Compose
- **Production**: AWS ECS with auto-scaling
- **Batch Processing**: AWS Batch with Spot instances
- **Distributed**: Multi-container worker setup

## 🎯 Usage Examples

### Build and Test Container
```bash
cd deployment/
docker build -t mito-pipeline-aws -f docker/Dockerfile .
docker run --rm mito-pipeline-aws benchmark
```

### Deploy to AWS
```bash
cd deployment
./scripts/deploy-scripts/build-and-push.sh --tag v1.0.0
```

### Monitor Performance
```bash
docker exec -it container_name /pipeline/scripts/monitor_container.sh
```

For detailed instructions, see the documentation in the `docs/` directory.
