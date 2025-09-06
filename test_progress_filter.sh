#!/bin/bash
# Test script for progress filtering

# Function to filter out verbose progress output while keeping important messages
filter_progress_spam() {
    # Remove lines that are predominantly percentage values
    grep -v -E "^[[:space:]]*[0-9]+\.[0-9]+%([[:space:]]+[0-9]+\.[0-9]+%)*[[:space:]]*$" | \
    grep -v -E "^[[:space:]]*-[[:space:]]*[0-9]+\.[0-9]+%([[:space:]]+[0-9]+\.[0-9]+%)*[[:space:]]*$" | \
    grep -v -E "^[[:space:]]*[0-9]+\.[0-9]+%-([[:space:]]*[0-9]+\.[0-9]+%)*[[:space:]]*$" | \
    # Keep lines that have actual content beyond just percentages
    grep -E "." || true
}

echo "Testing progress filter:"
echo "Input:"
cat << 'EOF'
  0.00% 0.01% 0.02% 0.03% 0.04% 0.05% 0.06%
Important message from prefetch
  1.00% 1.01% 1.02% 1.03% 1.04% 1.05%
Another important message
  2.00%-  2.01% 2.02% 2.03%
2025-09-06T19:02:01 prefetch.3.2.1: Current preference is set to retrieve SRA Normalized Format files
  3.00% 3.01% 3.02%
Final completion message
EOF

echo ""
echo "Filtered output:"
cat << 'EOF' | filter_progress_spam
  0.00% 0.01% 0.02% 0.03% 0.04% 0.05% 0.06%
Important message from prefetch
  1.00% 1.01% 1.02% 1.03% 1.04% 1.05%
Another important message
  2.00%-  2.01% 2.02% 2.03%
2025-09-06T19:02:01 prefetch.3.2.1: Current preference is set to retrieve SRA Normalized Format files
  3.00% 3.01% 3.02%
Final completion message
EOF
