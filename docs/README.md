# Documentation Directory

This directory contains additional documentation for the mitochondrial pipeline project.

## 📁 Contents

### **Setup and Installation**

#### `QUICK_SETUP.md`
**Purpose**: Rapid installation guide for getting started quickly
- **Audience**: New users, quick deployments
- **Content**: Essential installation steps, minimal configuration
- **Time**: 5-10 minutes to complete
- **Prerequisites**: Basic command line knowledge

#### `README_wild_mouse_scraper.md`
**Purpose**: Documentation for wild mouse genome data collection
- **Audience**: Researchers working with wild mouse populations
- **Content**: Data scraping tools, metadata collection, analysis workflows
- **Usage**: Specialized wild mouse genomics studies

## 🚀 Quick Navigation

### **Getting Started**
1. **New Users**: Start with [`QUICK_SETUP.md`](QUICK_SETUP.md)
2. **Wild Mouse Studies**: See [`README_wild_mouse_scraper.md`](README_wild_mouse_scraper.md)
3. **Advanced Deployment**: Check [`../deployment/docs/`](../deployment/docs/)

### **For Different Use Cases**
- **Basic Analysis**: [`QUICK_SETUP.md`](QUICK_SETUP.md) → [`../scripts/README.md`](../scripts/README.md)
- **Wild Mouse Studies**: [`README_wild_mouse_scraper.md`](README_wild_mouse_scraper.md)
- **Cloud Deployment**: [`../deployment/docs/AWS_DEPLOYMENT_GUIDE.md`](../deployment/docs/AWS_DEPLOYMENT_GUIDE.md)
- **Containerization**: [`../deployment/docs/DOCKER_DEPLOYMENT_GUIDE.md`](../deployment/docs/DOCKER_DEPLOYMENT_GUIDE.md)

## 📚 Documentation Hierarchy

### **Project Level**
```
├── README.md                    # Main project documentation
├── PROJECT_STRUCTURE.md         # Project organization guide
└── docs/                       # Additional documentation
    ├── README.md               # This file
    ├── QUICK_SETUP.md          # Quick installation
    └── README_wild_mouse_scraper.md  # Wild mouse tools
```

### **Deployment Documentation**
```
deployment/docs/
├── AWS_DEPLOYMENT_GUIDE.md         # Complete AWS deployment
├── AWS_PERFORMANCE_MONITORING.md   # Performance optimization
├── AWS_COST_OPTIMIZATION.md        # Cost reduction strategies
├── DOCKER_DEPLOYMENT_GUIDE.md      # Container deployment
└── google_drive_upload.md          # Google Drive integration
```

### **Component Documentation**
```
├── scripts/README.md            # Core pipeline scripts
├── data/README.md              # Sample data and formats
├── reference/README.md         # Reference genomes
└── tools/README.md             # Dependencies and tools
```

## 🎯 Documentation Types

### **Quick Start Guides**
- **Purpose**: Get users running quickly
- **Format**: Step-by-step instructions
- **Audience**: New users, time-constrained users
- **Examples**: `QUICK_SETUP.md`

### **Comprehensive Guides**
- **Purpose**: Complete understanding and configuration
- **Format**: Detailed explanations with examples
- **Audience**: Power users, administrators
- **Examples**: AWS deployment guides

### **Reference Documentation**
- **Purpose**: Look up specific information
- **Format**: Structured reference material
- **Audience**: All users for specific questions
- **Examples**: Component README files

### **Specialized Guides**
- **Purpose**: Domain-specific workflows
- **Format**: Focused on particular use cases
- **Audience**: Specialized researchers
- **Examples**: Wild mouse scraper documentation

## 📖 Reading Paths

### **First-Time Setup**
```
1. README.md (project overview)
   ↓
2. docs/QUICK_SETUP.md (installation)
   ↓
3. scripts/README.md (usage)
   ↓
4. data/README.md (sample data)
```

### **Production Deployment**
```
1. README.md (project overview)
   ↓
2. deployment/docs/AWS_DEPLOYMENT_GUIDE.md (deployment)
   ↓
3. deployment/docs/AWS_PERFORMANCE_MONITORING.md (optimization)
   ↓
4. deployment/docs/AWS_COST_OPTIMIZATION.md (cost control)
```

### **Wild Mouse Research**
```
1. README.md (project overview)
   ↓
2. docs/README_wild_mouse_scraper.md (specialized tools)
   ↓
3. scripts/README.md (core pipeline)
   ↓
4. data/README.md (working with metadata)
```

## 🔧 Documentation Standards

### **File Naming**
- **README.md**: Primary documentation for directories
- **UPPERCASE.md**: Standalone guides and references
- **descriptive_name.md**: Specific topic documentation

### **Structure Guidelines**
1. **Title**: Clear, descriptive title
2. **Overview**: Brief purpose statement
3. **Contents**: Table of contents for long documents
4. **Quick Start**: Immediate usage examples
5. **Detailed Sections**: Comprehensive coverage
6. **Troubleshooting**: Common issues and solutions
7. **References**: Links to related documentation

### **Formatting Standards**
- **Headers**: Use ATX-style headers (`#`, `##`, etc.)
- **Code blocks**: Use fenced code blocks with language hints
- **Lists**: Use `-` for unordered, `1.` for ordered lists
- **Emphasis**: Use `**bold**` and `*italic*` appropriately
- **Links**: Use relative paths when possible

## 🛠️ Maintenance

### **Keeping Documentation Current**
```bash
# Regular review checklist
1. Check links are working
2. Verify installation instructions
3. Update version numbers
4. Test code examples
5. Review for clarity
```

### **Documentation Testing**
```bash
# Test installation guides
./docs/test_quick_setup.sh

# Validate links
markdown-link-check docs/*.md

# Check formatting
markdownlint docs/*.md
```

## 🔍 Finding Information

### **Search Strategy**
1. **Start with main README.md** for project overview
2. **Check component READMEs** for specific areas
3. **Use deployment docs** for advanced configurations
4. **Search issue trackers** for known problems

### **Common Questions**
- **"How do I install?"** → [`QUICK_SETUP.md`](QUICK_SETUP.md)
- **"How do I run the pipeline?"** → [`../scripts/README.md`](../scripts/README.md)
- **"How do I deploy to AWS?"** → [`../deployment/docs/AWS_DEPLOYMENT_GUIDE.md`](../deployment/docs/AWS_DEPLOYMENT_GUIDE.md)
- **"How do I work with wild mouse data?"** → [`README_wild_mouse_scraper.md`](README_wild_mouse_scraper.md)
- **"What files do what?"** → [`../PROJECT_STRUCTURE.md`](../PROJECT_STRUCTURE.md)

## 📝 Contributing to Documentation

### **Adding New Documentation**
1. **Choose appropriate location**: Component-specific vs. general
2. **Follow naming conventions**: Use descriptive names
3. **Include examples**: Provide working code examples
4. **Test instructions**: Verify all steps work
5. **Update navigation**: Add links from related documents

### **Improving Existing Documentation**
1. **Fix broken links**: Check and update URLs
2. **Clarify instructions**: Simplify complex steps
3. **Add missing information**: Fill gaps in coverage
4. **Update for changes**: Keep current with code changes
5. **Improve formatting**: Enhance readability

## 📚 External Resources

### **Related Documentation**
- **NCBI SRA**: https://www.ncbi.nlm.nih.gov/sra/docs/
- **SAMtools**: http://www.htslib.org/doc/
- **BCFtools**: http://samtools.github.io/bcftools/
- **BWA**: http://bio-bwa.sourceforge.net/bwa.shtml
- **AWS Documentation**: https://docs.aws.amazon.com/
- **Docker Documentation**: https://docs.docker.com/

### **Community Resources**
- **Bioinformatics Forums**: https://www.biostars.org/
- **GitHub Issues**: Project-specific issue tracker
- **Stack Overflow**: Programming questions
- **Reddit Communities**: r/bioinformatics, r/computational_biology

This documentation structure provides comprehensive coverage while maintaining clear navigation paths for different user types and use cases.
