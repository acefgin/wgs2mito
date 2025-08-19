# Tools Directory

This directory contains tool configurations, dependencies, and utilities for the mitochondrial pipeline.

## 📁 Contents

### **Python Dependencies**

#### `requirements.txt`
**Purpose**: Python package dependencies for pipeline scripts
- **Format**: Standard pip requirements format
- **Usage**: `pip install -r requirements.txt`
- **Scope**: Python scripts in the project

## 🔧 Dependencies

### **Python Packages**
Current requirements include:
```bash
# Data processing
pandas>=1.5.0          # Data manipulation and analysis
numpy>=1.20.0           # Numerical computing

# Web scraping (for wild mouse data)
requests>=2.28.0        # HTTP library
beautifulsoup4>=4.11.0  # HTML parsing
lxml>=4.9.0            # XML/HTML parser

# Bioinformatics
biopython>=1.79         # Biological data processing
pysam>=0.19.0          # SAM/BAM file processing

# Utilities
click>=8.0.0           # Command line interface
tqdm>=4.64.0           # Progress bars
```

### **System Dependencies**
The pipeline also requires these system tools:
```bash
# Core bioinformatics tools
samtools>=1.15         # SAM/BAM processing
bcftools>=1.15         # Variant calling
bwa>=0.7.17            # Short read aligner
minimap2>=2.24         # Versatile aligner

# SRA tools
sra-tools>=3.0.0       # NCBI SRA toolkit

# System utilities
parallel               # GNU parallel processing
curl                   # Data download
wget                   # File retrieval
```

## 🚀 Installation

### **Python Environment Setup**
```bash
# Create virtual environment
python3 -m venv venv
source venv/bin/activate

# Install dependencies
pip install -r tools/requirements.txt

# Verify installation
python -c "import pandas, requests, Bio; print('All packages installed')"
```

### **Conda Environment**
```bash
# Using conda/mamba
conda create -n mito_pipeline python=3.9
conda activate mito_pipeline
pip install -r tools/requirements.txt

# Or use deployment conda environment
conda env create -f deployment/docker/environment.yml
```

### **System Tools Installation**
```bash
# Ubuntu/Debian
sudo apt update
sudo apt install samtools bcftools bwa minimap2 sra-toolkit parallel

# CentOS/RHEL/Rocky
sudo dnf install samtools bcftools bwa minimap2 sra-toolkit parallel

# macOS with Homebrew
brew install samtools bcftools bwa minimap2 sra-tools parallel
```

## 🔍 Tool Verification

### **Check Installed Tools**
```bash
# Python packages
pip list | grep -E "(pandas|requests|biopython)"

# System tools
samtools --version
bcftools --version
bwa 2>&1 | head -3
minimap2 --version
sam-dump --version
parallel --version
```

### **Automated Check Script**
```bash
#!/bin/bash
# tools/check_dependencies.sh

echo "=== Checking Python Dependencies ==="
python -c "
import sys
packages = ['pandas', 'requests', 'Bio', 'pysam', 'click']
for pkg in packages:
    try:
        __import__(pkg)
        print(f'✓ {pkg}')
    except ImportError:
        print(f'✗ {pkg} - NOT FOUND')
        sys.exit(1)
"

echo "=== Checking System Tools ==="
tools=("samtools" "bcftools" "bwa" "minimap2" "sam-dump" "parallel")
for tool in "${tools[@]}"; do
    if command -v "$tool" >/dev/null 2>&1; then
        echo "✓ $tool"
    else
        echo "✗ $tool - NOT FOUND"
        exit 1
    fi
done

echo "=== All dependencies verified ==="
```

## 📦 Package Management

### **Updating Dependencies**
```bash
# Update requirements file
pip freeze > tools/requirements.txt

# Update specific package
pip install --upgrade pandas
pip freeze | grep pandas >> tools/requirements.txt
```

### **Version Pinning**
```bash
# Pin exact versions for reproducibility
pip freeze | grep -E "pandas|requests" > tools/requirements_exact.txt

# Use flexible versioning for development
echo "pandas>=1.5.0,<2.0.0" > tools/requirements_flexible.txt
```

## 🐳 Container Integration

### **Docker Environment**
The tools are automatically installed in Docker containers:
```dockerfile
# In deployment/docker/Dockerfile
COPY tools/requirements.txt /tmp/
RUN pip install -r /tmp/requirements.txt
```

### **Container Tool Check**
```bash
# Test in container
docker run --rm mito-pipeline-aws python -c "import pandas; print('OK')"
docker run --rm mito-pipeline-aws samtools --version
```

## 🔧 Configuration

### **Environment Variables**
```bash
# Python optimization
export PYTHONPATH="${PYTHONPATH}:$(pwd)/scripts"
export PYTHONUNBUFFERED=1

# Tool paths (if custom installation)
export PATH="/custom/bin:$PATH"
export LD_LIBRARY_PATH="/custom/lib:$LD_LIBRARY_PATH"
```

### **Custom Tool Locations**
```bash
# For non-standard installations
export SAMTOOLS_PATH="/opt/samtools/bin/samtools"
export BWA_PATH="/opt/bwa/bin/bwa"

# Use in scripts
${SAMTOOLS_PATH:-samtools} --version
```

## 📊 Tool Usage Statistics

### **Python Script Dependencies**
- **`fetch_wild_mouse_genomes.py`**: requests, beautifulsoup4, pandas
- **Future analysis scripts**: numpy, matplotlib, biopython
- **Data processing**: pandas, pysam

### **Pipeline Tool Usage**
- **`seqGet.sh`**: samtools, bcftools, bwa/minimap2, sra-tools
- **`rodent_mito_consensus_get.sh`**: samtools, bcftools, sra-tools
- **`download_wild_mouse_bams.sh`**: curl, wget

## 🛠️ Troubleshooting

### **Common Issues**

#### Python Import Errors
```bash
# Check Python path
python -c "import sys; print(sys.path)"

# Reinstall packages
pip uninstall -y pandas requests
pip install -r tools/requirements.txt
```

#### Tool Not Found
```bash
# Check PATH
echo $PATH
which samtools

# Add to PATH
export PATH="/usr/local/bin:$PATH"
```

#### Version Conflicts
```bash
# Check versions
pip show pandas
samtools --version

# Update tools
pip install --upgrade pandas
# or system package manager for tools
```

### **Performance Optimization**
```bash
# Use multiple cores
export OMP_NUM_THREADS=4
export PARALLEL=4

# Optimize Python
export PYTHONOPTIMIZE=1
```

## 📚 Additional Resources

### **Documentation Links**
- **pip requirements**: https://pip.pypa.io/en/stable/reference/requirements-file-format/
- **conda environments**: https://docs.conda.io/projects/conda/en/latest/user-guide/tasks/manage-environments.html
- **samtools manual**: http://www.htslib.org/doc/samtools.html
- **bcftools manual**: http://samtools.github.io/bcftools/bcftools.html

### **Alternative Installation Methods**
- **Bioconda**: `conda install -c bioconda samtools bcftools bwa`
- **Docker**: Pre-built containers with all tools
- **Singularity**: HPC-compatible containers
- **Environment modules**: For cluster environments

## 🤝 Contributing

When adding new dependencies:

1. **Test thoroughly**: Ensure compatibility with existing tools
2. **Pin versions**: Specify minimum required versions
3. **Document usage**: Note which scripts require new dependencies
4. **Update containers**: Ensure Docker/conda environments include new tools
5. **Check licenses**: Verify license compatibility for all tools
