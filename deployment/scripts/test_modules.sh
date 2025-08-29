#!/usr/bin/env bash
# Test script to verify modular architecture functionality
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODULES_DIR="$SCRIPT_DIR/modules"

echo "=================================================="
echo "TESTING MODULAR PIPELINE ARCHITECTURE"
echo "=================================================="

# Test module loading
echo "Testing module loading..."

test_module_loading() {
    local module_name="$1"
    local module_path="$MODULES_DIR/${module_name}.sh"
    
    if [[ -f "$module_path" ]]; then
        echo "✓ Module found: $module_name"
        # Test that the module can be sourced without errors
        if source "$module_path" 2>/dev/null; then
            echo "✓ Module loads successfully: $module_name"
        else
            echo "✗ Module load failed: $module_name"
            return 1
        fi
    else
        echo "✗ Module not found: $module_path"
        return 1
    fi
}

# Test all modules
modules=("config_setup" "logging_utils" "tools_check" "sra_config" "srr_processing" "parallel_processing" "gdrive_upload")

all_passed=true
for module in "${modules[@]}"; do
    if ! test_module_loading "$module"; then
        all_passed=false
    fi
done

echo ""
echo "Testing module initialization..."

# Test basic initialization sequence (like in main script)
if source "$MODULES_DIR/config_setup.sh"; then
    echo "✓ Config module sourced"
    if setup_configuration 2>/dev/null; then
        echo "✓ Configuration setup completed"
    else
        echo "✗ Configuration setup failed"
        all_passed=false
    fi
    
    if setup_colors 2>/dev/null; then
        echo "✓ Color setup completed"
    else
        echo "✗ Color setup failed"  
        all_passed=false
    fi
else
    echo "✗ Failed to source config module"
    all_passed=false
fi

echo ""
echo "Testing function exports..."

# Test that key functions are properly exported
key_functions=("log_info" "safe_execute" "monitor_progress" "process_aligned_srr")
for func in "${key_functions[@]}"; do
    if declare -F "$func" >/dev/null 2>&1; then
        echo "✓ Function exported: $func"
    else
        echo "✗ Function not found: $func" 
        all_passed=false
    fi
done

echo ""
echo "Testing main script syntax..."

# Test that the main modular script has valid syntax
if bash -n "$SCRIPT_DIR/seqGet_aws_modular.sh"; then
    echo "✓ Main script syntax is valid"
else
    echo "✗ Main script has syntax errors"
    all_passed=false
fi

echo ""
echo "=================================================="
if [[ "$all_passed" == true ]]; then
    echo "✓ ALL TESTS PASSED - Modular architecture is functional"
    exit 0
else
    echo "✗ SOME TESTS FAILED - Check module configuration"
    exit 1
fi
