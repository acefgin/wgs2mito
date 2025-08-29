# Pipeline Modules

This directory contains the modular components of the Mitochondrial Sequence Extraction Pipeline. The pipeline has been refactored from a single large script into separate, focused modules for better maintainability and separation of concerns.

## Module Overview

### Core Modules

1. **`config_setup.sh`** - Configuration and Environment Setup
   - Main configuration variables
   - Storage directory setup
   - Color and symbol definitions
   - Subspecies reference selection
   - Environment variable management

2. **`logging_utils.sh`** - Logging and Monitoring Utilities
   - Unified logging functions (ERROR, SUCCESS, INFO, WARNING)
   - Progress monitoring with file growth tracking
   - Thread-safe atomic counters for parallel processing
   - Job status tracking for parallel execution

3. **`tools_check.sh`** - Tool Availability and Setup
   - Check availability of required tools (samtools, bcftools)
   - Check SRA tools (sam-dump, fasterq-dump, etc.)
   - Check alignment tools (minimap2, bwa)
   - Reference genome indexing
   - Storage usage monitoring
   - Parallel processing availability check

4. **`sra_config.sh`** - SRA Configuration and Cache Management
   - SRA tools configuration for mounted volumes
   - Cache management and optimization
   - SRA alignment detection
   - Cleanup functions for failed SRRs
   - User permission handling for non-aligned SRRs

5. **`srr_processing.sh`** - Main SRR Processing Functions
   - Mitochondrial sequence extraction methods:
     - sam-dump extraction (for pre-aligned data)
     - minimap2 streaming alignment
     - adaptive streaming (sam-dump + realignment)
     - original FASTQ extraction (alignment-free)
   - BAM file processing and consensus building
   - SRR processing workflows for aligned/non-aligned data

6. **`parallel_processing.sh`** - Parallel Processing and Monitoring
   - Parallel job execution using GNU parallel
   - Real-time progress monitoring for parallel jobs
   - Job status tracking and display
   - Sequential processing fallback
   - Thread-safe counter management

7. **`gdrive_upload.sh`** - Google Drive Upload Functionality
   - Google Drive integration and setup
   - File upload with progress tracking
   - Upload tag management (prevents duplicate uploads)
   - Dependency checking (curl, jq)
   - User interaction for upload decisions

## Module Dependencies

```
config_setup.sh (base configuration)
    ↓
logging_utils.sh (depends on config for colors/symbols)
    ↓
tools_check.sh (depends on config and logging)
    ↓
sra_config.sh (depends on config and logging)
    ↓
srr_processing.sh (depends on all above modules)
    ↓
parallel_processing.sh (depends on srr_processing)
    ↓
gdrive_upload.sh (depends on config and logging)
```

## Usage

### Main Script
The main script `seqGet_aws_modular.sh` automatically loads all modules in the correct order and orchestrates the pipeline execution.

```bash
# Run the modular pipeline
./seqGet_aws_modular.sh [accession_list.txt]
```

### Individual Modules
Modules can be sourced individually for testing or custom workflows:

```bash
# Load configuration
source modules/config_setup.sh
initialize_configuration

# Load logging
source modules/logging_utils.sh
initialize_logs

# Check tools
source modules/tools_check.sh
initialize_tools
```

## Key Benefits of Modular Architecture

1. **Separation of Concerns**: Each module has a specific responsibility
2. **Maintainability**: Easier to update, debug, and extend individual components
3. **Testability**: Modules can be tested independently
4. **Reusability**: Functions can be reused across different scripts
5. **Readability**: Smaller, focused files are easier to understand
6. **Parallel Safety**: Proper function exports for parallel processing

## Module Functions Export

All modules export their functions for use in parallel processing contexts. The main script handles the export of all necessary functions and environment variables to ensure parallel jobs have access to all required functionality.

## Configuration

Most configuration is centralized in `config_setup.sh`, but modules can be configured independently by modifying their respective files. Key configuration areas:

- **Storage paths**: Mounted volumes, temp directories
- **Processing options**: Alignment mode, parallel processing
- **Tool preferences**: Aligner choice, SRA tool options  
- **Upload settings**: Google Drive configuration
- **Display options**: Colors, progress intervals

## Extending the Pipeline

To add new functionality:

1. Create a new module file in this directory
2. Follow the existing naming pattern: `feature_name.sh`
3. Export all functions that need to be available to parallel jobs
4. Add the module to the loading sequence in the main script
5. Update this README with the new module information

## Troubleshooting

- Ensure all modules are present in the `modules/` directory
- Check that modules are executable and readable
- Verify module dependencies are loaded in the correct order
- Use the logging functions for consistent error reporting
- Check storage permissions for temp directories and output paths
