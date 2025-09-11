#!/usr/bin/env python3
"""
AWS Instance Launcher for MT Pipeline
=====================================

This tool launches AWS EC2 instances using launch templates and automatically
deploys the mitochondrial pipeline with configurable parameters.

Features:
- Launch instances from EC2 launch templates
- Configure parallel jobs and threads per job
- Upload custom SRR lists and reference files
- Monitor pipeline progress
- Download results automatically

Usage:
    python aws_launcher.py --config config.yaml
    python aws_launcher.py --template lt-0848abb6db22eebe3 --srr-list srrs.txt --reference reference_mt.fasta
"""

import argparse
import boto3
import json
import logging
import os
import sys
import time
import yaml
from datetime import datetime
from pathlib import Path
from typing import Dict, List, Optional, Tuple

# Configure logging
logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s - %(levelname)s - %(message)s',
    handlers=[
        logging.FileHandler('aws_launcher.log'),
        logging.StreamHandler(sys.stdout)
    ]
)
logger = logging.getLogger(__name__)

class AWSMTPipelineLauncher:
    """AWS EC2 launcher for MT Pipeline with comprehensive configuration."""
    
    def __init__(self, config_file: Optional[str] = None):
        """Initialize the launcher with configuration."""
        self.config = self._load_config(config_file)
        self.ec2_client = boto3.client('ec2', region_name=self.config.get('aws_region', 'us-east-1'))
        self.s3_client = boto3.client('s3', region_name=self.config.get('aws_region', 'us-east-1'))
        
        # Track launched instances
        self.launched_instances = []
        
    def _load_config(self, config_file: Optional[str]) -> Dict:
        """Load configuration from YAML file or use defaults."""
        default_config = {
            'aws_region': 'us-east-1',
            'instance_type': 'm7gd.2xlarge',
            'key_pair': 'mito_pipeline',
            'security_group': 'sg-0c7bb0118b487cb09',
            'subnet_id': None,  # Use default VPC subnet
            'pipeline': {
                'parallel_jobs': 2,
                'threads_per_job': 4,
                'enable_gdrive': True,
                'auto_upload_gdrive': True,
                'cleanup_bams': True
            },
            'storage': {
                's3_bucket': None,  # Optional S3 bucket for data transfer
                'ebs_volume_size': 100,  # GB
                'use_instance_store': True
            },
            'monitoring': {
                'check_interval': 300,  # seconds
                'max_runtime': 14400,   # 4 hours max
                'auto_terminate': True
            }
        }
        
        if config_file and os.path.exists(config_file):
            with open(config_file, 'r') as f:
                user_config = yaml.safe_load(f)
                # Merge user config with defaults
                default_config.update(user_config)
                logger.info(f"Loaded configuration from {config_file}")
        else:
            logger.info("Using default configuration")
            
        return default_config
    
    def list_launch_templates(self) -> List[Dict]:
        """List available launch templates."""
        try:
            response = self.ec2_client.describe_launch_templates()
            templates = []
            
            for template in response['LaunchTemplates']:
                template_info = {
                    'id': template['LaunchTemplateId'],
                    'name': template['LaunchTemplateName'],
                    'version': template['LatestVersionNumber'],
                    'created': template['CreateTime'].strftime('%Y-%m-%d %H:%M:%S')
                }
                templates.append(template_info)
                
            return templates
            
        except Exception as e:
            logger.error(f"Failed to list launch templates: {e}")
            return []
    
    def get_template_details(self, template_id: str) -> Optional[Dict]:
        """Get detailed information about a launch template."""
        try:
            response = self.ec2_client.describe_launch_template_versions(
                LaunchTemplateId=template_id,
                Versions=['$Latest']
            )
            
            if response['LaunchTemplateVersions']:
                version = response['LaunchTemplateVersions'][0]
                template_data = version['LaunchTemplateData']
                
                return {
                    'template_id': template_id,
                    'version': version['VersionNumber'],
                    'instance_type': template_data.get('InstanceType', 'Unknown'),
                    'ami_id': template_data.get('ImageId', 'Unknown'),
                    'key_name': template_data.get('KeyName', 'Unknown'),
                    'security_groups': [sg['GroupId'] for sg in template_data.get('SecurityGroupIds', [])],
                    'user_data': template_data.get('UserData', '')
                }
                
        except Exception as e:
            logger.error(f"Failed to get template details: {e}")
            return None
    
    def upload_files_to_s3(self, files: Dict[str, str]) -> Dict[str, str]:
        """Upload local files to S3 and return S3 URLs."""
        if not self.config['storage'].get('s3_bucket'):
            logger.warning("No S3 bucket configured, skipping file upload")
            return {}
            
        s3_urls = {}
        bucket = self.config['storage']['s3_bucket']
        
        for file_type, local_path in files.items():
            if not os.path.exists(local_path):
                logger.warning(f"File not found: {local_path}")
                continue
                
            # Create S3 key with timestamp
            timestamp = datetime.now().strftime('%Y%m%d_%H%M%S')
            filename = os.path.basename(local_path)
            s3_key = f"mt_pipeline/{timestamp}/{file_type}/{filename}"
            
            try:
                self.s3_client.upload_file(local_path, bucket, s3_key)
                s3_url = f"s3://{bucket}/{s3_key}"
                s3_urls[file_type] = s3_url
                logger.info(f"Uploaded {file_type}: {s3_url}")
                
            except Exception as e:
                logger.error(f"Failed to upload {file_type} to S3: {e}")
                
        return s3_urls
    
    def generate_user_data_script(self, srr_list_path: str, reference_path: str, 
                                s3_urls: Dict[str, str] = None) -> str:
        """Generate user data script for EC2 instance initialization."""
        
        # Pipeline configuration
        parallel_jobs = self.config['pipeline']['parallel_jobs']
        threads_per_job = self.config['pipeline']['threads_per_job']
        enable_gdrive = str(self.config['pipeline']['enable_gdrive']).lower()
        auto_upload = str(self.config['pipeline']['auto_upload_gdrive']).lower()
        
        # Generate user data script
        user_data = f"""#!/bin/bash
set -euo pipefail

# Log everything
exec > >(tee -a /var/log/mt_pipeline_init.log) 2>&1
echo "=== MT Pipeline Instance Initialization Started at $(date) ==="

# Update system and install dependencies
echo "Updating system packages..."
apt-get update -y
apt-get install -y awscli python3-pip git docker.io docker-compose

# Install micromamba for conda environment
echo "Installing micromamba..."
curl -Ls https://micro.mamba.pm/api/micromamba/linux-64/latest | tar -xvj bin/micromamba
sudo mv bin/micromamba /usr/local/bin/
rm -rf bin/

# Create pipeline user and directory
echo "Setting up pipeline environment..."
useradd -m -s /bin/bash pipeline || true
mkdir -p /home/pipeline/mt_pipeline
chown pipeline:pipeline /home/pipeline/mt_pipeline

# Clone the repository (assuming it's accessible)
echo "Setting up pipeline code..."
cd /home/pipeline
# Note: Replace with actual repository URL
# git clone https://github.com/your-repo/rodent_mt_seq.git mt_pipeline || echo "Repository clone failed - using local setup"

# Create directory structure
mkdir -p /home/pipeline/mt_pipeline/{{scripts,reference,data,results}}

# Copy essential scripts (these would be embedded or downloaded)
cat > /home/pipeline/mt_pipeline/scripts/mt_launcher.sh << 'SCRIPT_EOF'
{self._get_embedded_script('mt_launcher.sh')}
SCRIPT_EOF

cat > /home/pipeline/mt_pipeline/scripts/mt_setup.sh << 'SCRIPT_EOF'
{self._get_embedded_script('mt_setup.sh')}
SCRIPT_EOF

cat > /home/pipeline/mt_pipeline/scripts/mt_coordinator.sh << 'SCRIPT_EOF'
{self._get_embedded_script('mt_coordinator.sh')}
SCRIPT_EOF

cat > /home/pipeline/mt_pipeline/scripts/mt_processor.sh << 'SCRIPT_EOF'
{self._get_embedded_script('mt_processor.sh')}
SCRIPT_EOF

# Make scripts executable
chmod +x /home/pipeline/mt_pipeline/scripts/*.sh

# Download input files
echo "Downloading input files..."
cd /home/pipeline/mt_pipeline

# Download SRR list
if [[ -n "{s3_urls.get('srr_list', '') if s3_urls else ''}" ]]; then
    aws s3 cp "{s3_urls.get('srr_list', '')}" data/srrs.txt
else
    # Create default SRR list from parameter
    cat > data/srrs.txt << 'SRR_EOF'
{self._read_file_content(srr_list_path)}
SRR_EOF
fi

# Download reference file
if [[ -n "{s3_urls.get('reference', '') if s3_urls else ''}" ]]; then
    aws s3 cp "{s3_urls.get('reference', '')}" reference/reference_mt.fasta
else
    # Copy reference from parameter
    cat > reference/reference_mt.fasta << 'REF_EOF'
{self._read_file_content(reference_path)}
REF_EOF
fi

# Set up micromamba environment
echo "Setting up conda environment..."
su - pipeline -c "
export MAMBA_ROOT_PREFIX=/home/pipeline/micromamba
export PATH=/usr/local/bin:\$PATH
micromamba create -n mito_pipeline -c conda-forge -c bioconda -y \\
    python=3.9 \\
    bwa=0.7.17 \\
    samtools=1.17 \\
    bcftools=1.17 \\
    minimap2=2.24 \\
    sra-tools=3.0.3 \\
    parallel=20230722 \\
    pigz=2.7
"

# Configure environment variables
cat > /home/pipeline/mt_pipeline/pipeline_env.sh << 'ENV_EOF'
export PARALLEL_JOBS={parallel_jobs}
export THREADS_PER_JOB={threads_per_job}
export ENABLE_GOOGLE_DRIVE={enable_gdrive}
export AUTO_UPLOAD_GDRIVE={auto_upload}
export MAMBA_ROOT_PREFIX=/home/pipeline/micromamba
export PATH=/usr/local/bin:$PATH
ENV_EOF

# Create pipeline runner script
cat > /home/pipeline/mt_pipeline/run_pipeline.sh << 'RUNNER_EOF'
#!/bin/bash
set -euo pipefail

# Source environment
source /home/pipeline/mt_pipeline/pipeline_env.sh

# Activate micromamba environment
eval "$(micromamba shell hook --shell=bash)"
micromamba activate mito_pipeline

# Change to pipeline directory
cd /home/pipeline/mt_pipeline

# Create output directory with timestamp
TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
OUTPUT_DIR="/mnt/data/mt_results_$TIMESTAMP"
mkdir -p "$OUTPUT_DIR"

# Run the pipeline
echo "Starting MT pipeline with configuration:"
echo "  Parallel jobs: $PARALLEL_JOBS"
echo "  Threads per job: $THREADS_PER_JOB"
echo "  Output directory: $OUTPUT_DIR"
echo "  Google Drive upload: $ENABLE_GOOGLE_DRIVE"

# Execute the background pipeline
bash scripts/mt_launcher.sh \\
    data/srrs.txt \\
    reference/reference_mt.fasta \\
    "$OUTPUT_DIR" \\
    --jobs "$PARALLEL_JOBS" \\
    --threads "$THREADS_PER_JOB"

# Signal completion
echo "Pipeline completed at $(date)"
touch /home/pipeline/mt_pipeline/PIPELINE_COMPLETED

# Create completion summary
echo "=== PIPELINE COMPLETION SUMMARY ===" > /home/pipeline/mt_pipeline/completion_summary.txt
echo "Completion time: $(date)" >> /home/pipeline/mt_pipeline/completion_summary.txt
echo "Output directory: $OUTPUT_DIR" >> /home/pipeline/mt_pipeline/completion_summary.txt
echo "Configuration:" >> /home/pipeline/mt_pipeline/completion_summary.txt
echo "  - Parallel jobs: $PARALLEL_JOBS" >> /home/pipeline/mt_pipeline/completion_summary.txt
echo "  - Threads per job: $THREADS_PER_JOB" >> /home/pipeline/mt_pipeline/completion_summary.txt

if [[ -f "$OUTPUT_DIR/run_summary.tsv" ]]; then
    PROCESSED_COUNT=$(tail -n +2 "$OUTPUT_DIR/run_summary.tsv" | wc -l)
    echo "  - Processed samples: $PROCESSED_COUNT" >> /home/pipeline/mt_pipeline/completion_summary.txt
fi

cat /home/pipeline/mt_pipeline/completion_summary.txt
RUNNER_EOF

chmod +x /home/pipeline/mt_pipeline/run_pipeline.sh

# Set ownership
chown -R pipeline:pipeline /home/pipeline/mt_pipeline

# Start pipeline automatically
echo "Starting MT pipeline..."
su - pipeline -c "/home/pipeline/mt_pipeline/run_pipeline.sh" &

echo "=== MT Pipeline Instance Initialization Completed at $(date) ==="
echo "Pipeline is now running in background. Check /home/pipeline/mt_pipeline/ for progress."
"""
        
        return user_data
    
    def _get_embedded_script(self, script_name: str) -> str:
        """Get embedded script content from the root scripts directory."""
        script_path = os.path.join(os.path.dirname(__file__), '..', 'scripts', script_name)
        
        try:
            if os.path.exists(script_path):
                with open(script_path, 'r') as f:
                    content = f.read()
                logger.info(f"Loaded script content for {script_name} ({len(content)} bytes)")
                return content
            else:
                logger.warning(f"Script not found: {script_path}")
                return f"""#!/bin/bash
# {script_name} - Script not found at build time
echo "ERROR: Script {script_name} not found during deployment"
echo "Expected location: {script_path}"
exit 1
"""
        except Exception as e:
            logger.error(f"Error reading script {script_name}: {e}")
            return f"""#!/bin/bash
# {script_name} - Error loading script
echo "ERROR: Failed to load script {script_name}: {e}"
exit 1
"""
    
    def _read_file_content(self, file_path: str) -> str:
        """Read local file content for embedding in user data."""
        try:
            if os.path.exists(file_path):
                with open(file_path, 'r') as f:
                    return f.read()
            else:
                logger.warning(f"File not found: {file_path}")
                return f"# File not found: {file_path}"
        except Exception as e:
            logger.error(f"Error reading file {file_path}: {e}")
            return f"# Error reading file: {e}"
    
    def launch_instance(self, template_id: str, srr_list_path: str, 
                       reference_path: str, instance_name: Optional[str] = None) -> Optional[str]:
        """Launch EC2 instance with MT pipeline configuration."""
        
        try:
            # Upload files to S3 if configured
            s3_urls = {}
            if self.config['storage'].get('s3_bucket'):
                files_to_upload = {
                    'srr_list': srr_list_path,
                    'reference': reference_path
                }
                s3_urls = self.upload_files_to_s3(files_to_upload)
            
            # Generate user data script
            user_data = self.generate_user_data_script(srr_list_path, reference_path, s3_urls)
            
            # Prepare launch parameters
            launch_params = {
                'LaunchTemplateId': template_id,
                'MinCount': 1,
                'MaxCount': 1,
                'UserData': user_data
            }
            
            # Add instance name tag
            if not instance_name:
                timestamp = datetime.now().strftime('%Y%m%d_%H%M%S')
                instance_name = f"mt-pipeline-{timestamp}"
            
            launch_params['TagSpecifications'] = [
                {
                    'ResourceType': 'instance',
                    'Tags': [
                        {'Key': 'Name', 'Value': instance_name},
                        {'Key': 'Project', 'Value': 'MT-Pipeline'},
                        {'Key': 'LaunchedBy', 'Value': 'aws_launcher'},
                        {'Key': 'LaunchTime', 'Value': datetime.now().isoformat()}
                    ]
                }
            ]
            
            # Launch instance
            logger.info(f"Launching instance with template {template_id}...")
            response = self.ec2_client.run_instances(**launch_params)
            
            instance_id = response['Instances'][0]['InstanceId']
            self.launched_instances.append(instance_id)
            
            logger.info(f"✓ Instance launched successfully: {instance_id}")
            logger.info(f"  Instance name: {instance_name}")
            logger.info(f"  Template: {template_id}")
            
            return instance_id
            
        except Exception as e:
            logger.error(f"Failed to launch instance: {e}")
            return None
    
    def monitor_instance(self, instance_id: str) -> Dict:
        """Monitor instance status and pipeline progress."""
        try:
            # Get instance details
            response = self.ec2_client.describe_instances(InstanceIds=[instance_id])
            instance = response['Reservations'][0]['Instances'][0]
            
            status_info = {
                'instance_id': instance_id,
                'state': instance['State']['Name'],
                'public_ip': instance.get('PublicIpAddress'),
                'private_ip': instance.get('PrivateIpAddress'),
                'launch_time': instance['LaunchTime'].strftime('%Y-%m-%d %H:%M:%S'),
                'instance_type': instance['InstanceType'],
                'pipeline_status': 'unknown'
            }
            
            # If instance is running, try to check pipeline status
            if status_info['state'] == 'running' and status_info['public_ip']:
                # This would require SSH access to check pipeline status
                # For now, just return the instance status
                pass
            
            return status_info
            
        except Exception as e:
            logger.error(f"Failed to monitor instance {instance_id}: {e}")
            return {'instance_id': instance_id, 'error': str(e)}
    
    def terminate_instance(self, instance_id: str) -> bool:
        """Terminate an EC2 instance."""
        try:
            self.ec2_client.terminate_instances(InstanceIds=[instance_id])
            logger.info(f"✓ Initiated termination of instance: {instance_id}")
            return True
        except Exception as e:
            logger.error(f"Failed to terminate instance {instance_id}: {e}")
            return False
    
    def list_running_instances(self) -> List[Dict]:
        """List running MT pipeline instances."""
        try:
            response = self.ec2_client.describe_instances(
                Filters=[
                    {'Name': 'tag:Project', 'Values': ['MT-Pipeline']},
                    {'Name': 'instance-state-name', 'Values': ['pending', 'running']}
                ]
            )
            
            instances = []
            for reservation in response['Reservations']:
                for instance in reservation['Instances']:
                    # Get instance name from tags
                    name = 'Unknown'
                    for tag in instance.get('Tags', []):
                        if tag['Key'] == 'Name':
                            name = tag['Value']
                            break
                    
                    instance_info = {
                        'instance_id': instance['InstanceId'],
                        'name': name,
                        'state': instance['State']['Name'],
                        'instance_type': instance['InstanceType'],
                        'public_ip': instance.get('PublicIpAddress'),
                        'launch_time': instance['LaunchTime'].strftime('%Y-%m-%d %H:%M:%S')
                    }
                    instances.append(instance_info)
            
            return instances
            
        except Exception as e:
            logger.error(f"Failed to list instances: {e}")
            return []

def main():
    """Main CLI interface."""
    parser = argparse.ArgumentParser(
        description='AWS Instance Launcher for MT Pipeline',
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""
Examples:
  # List available launch templates
  python aws_launcher.py --list-templates
  
  # Launch instance with template
  python aws_launcher.py --template lt-0848abb6db22eebe3 --srr-list srrs.txt --reference reference_mt.fasta
  
  # Launch with custom configuration
  python aws_launcher.py --config my_config.yaml --template lt-0848abb6db22eebe3 --srr-list srrs.txt --reference reference_mt.fasta
  
  # Monitor running instances
  python aws_launcher.py --monitor
  
  # Terminate instance
  python aws_launcher.py --terminate i-1234567890abcdef0
        """
    )
    
    # Configuration options
    parser.add_argument('--config', help='Configuration YAML file')
    parser.add_argument('--template', help='EC2 launch template ID')
    parser.add_argument('--srr-list', help='Path to SRR list file')
    parser.add_argument('--reference', help='Path to reference FASTA file')
    parser.add_argument('--name', help='Instance name (optional)')
    
    # Pipeline configuration
    parser.add_argument('--jobs', type=int, help='Number of parallel jobs')
    parser.add_argument('--threads', type=int, help='Threads per job')
    parser.add_argument('--no-gdrive', action='store_true', help='Disable Google Drive upload')
    
    # Management commands
    parser.add_argument('--list-templates', action='store_true', help='List available launch templates')
    parser.add_argument('--template-details', help='Get details for specific template')
    parser.add_argument('--monitor', action='store_true', help='Monitor running instances')
    parser.add_argument('--terminate', help='Terminate specific instance')
    
    args = parser.parse_args()
    
    # Initialize launcher
    launcher = AWSMTPipelineLauncher(args.config)
    
    # Override config with command line arguments
    if args.jobs:
        launcher.config['pipeline']['parallel_jobs'] = args.jobs
    if args.threads:
        launcher.config['pipeline']['threads_per_job'] = args.threads
    if args.no_gdrive:
        launcher.config['pipeline']['enable_gdrive'] = False
    
    # Handle different commands
    if args.list_templates:
        templates = launcher.list_launch_templates()
        if templates:
            print("\\nAvailable Launch Templates:")
            print("-" * 80)
            for template in templates:
                print(f"ID: {template['id']}")
                print(f"Name: {template['name']}")
                print(f"Version: {template['version']}")
                print(f"Created: {template['created']}")
                print("-" * 40)
        else:
            print("No launch templates found.")
        return
    
    if args.template_details:
        details = launcher.get_template_details(args.template_details)
        if details:
            print(f"\\nTemplate Details: {args.template_details}")
            print("-" * 50)
            for key, value in details.items():
                print(f"{key}: {value}")
        else:
            print(f"Template not found: {args.template_details}")
        return
    
    if args.monitor:
        instances = launcher.list_running_instances()
        if instances:
            print("\\nRunning MT Pipeline Instances:")
            print("-" * 80)
            for instance in instances:
                print(f"ID: {instance['instance_id']}")
                print(f"Name: {instance['name']}")
                print(f"State: {instance['state']}")
                print(f"Type: {instance['instance_type']}")
                print(f"Public IP: {instance['public_ip'] or 'None'}")
                print(f"Launch Time: {instance['launch_time']}")
                print("-" * 40)
        else:
            print("No running MT pipeline instances found.")
        return
    
    if args.terminate:
        if launcher.terminate_instance(args.terminate):
            print(f"✓ Initiated termination of instance: {args.terminate}")
        else:
            print(f"✗ Failed to terminate instance: {args.terminate}")
        return
    
    # Launch instance
    if args.template and args.srr_list and args.reference:
        if not os.path.exists(args.srr_list):
            print(f"Error: SRR list file not found: {args.srr_list}")
            return
        
        if not os.path.exists(args.reference):
            print(f"Error: Reference file not found: {args.reference}")
            return
        
        print(f"Launching MT Pipeline instance...")
        print(f"  Template: {args.template}")
        print(f"  SRR List: {args.srr_list}")
        print(f"  Reference: {args.reference}")
        print(f"  Parallel Jobs: {launcher.config['pipeline']['parallel_jobs']}")
        print(f"  Threads per Job: {launcher.config['pipeline']['threads_per_job']}")
        
        instance_id = launcher.launch_instance(
            args.template, 
            args.srr_list, 
            args.reference,
            args.name
        )
        
        if instance_id:
            print(f"\\n✓ Instance launched successfully: {instance_id}")
            print(f"\\nMonitor progress with:")
            print(f"  python aws_launcher.py --monitor")
            print(f"\\nTerminate when done with:")
            print(f"  python aws_launcher.py --terminate {instance_id}")
        else:
            print("✗ Failed to launch instance")
    else:
        parser.print_help()

if __name__ == '__main__':
    main()
