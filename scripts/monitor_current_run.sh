#!/bin/bash
# Quick monitoring script for current pipeline run

echo "=== MT Pipeline Process Monitor ==="
echo "Current time: $(date)"
echo ""

# Check for active fasterq-dump processes
echo "Active fasterq-dump processes:"
ps aux | grep fasterq-dump | grep -v grep | while read -r line; do
    pid=$(echo "$line" | awk '{print $2}')
    cpu_pct=$(echo "$line" | awk '{print $3}')
    mem_pct=$(echo "$line" | awk '{print $4}')
    cpu_time=$(echo "$line" | awk '{print $10}')
    cmd=$(echo "$line" | awk '{for(i=11;i<=NF;i++) printf "%s ", $i; print ""}')
    
    echo "  PID $pid: CPU=${cpu_pct}%, Memory=${mem_pct}%, Time=${cpu_time}"
    echo "    Command: $cmd"
    
    # Check if process is actually using CPU
    if (( $(echo "$cpu_pct > 1.0" | bc -l 2>/dev/null || echo 0) )); then
        echo "    Status: ✓ ACTIVE (using CPU)"
    else
        echo "    Status: ? IDLE (check if hung)"
    fi
done

if ! pgrep -f fasterq-dump >/dev/null; then
    echo "  No fasterq-dump processes found"
fi

echo ""

# Check disk usage
echo "Disk Usage:"
if [[ -d "/mnt/data" ]]; then
    echo "  NVMe (/mnt/data): $(df -h /mnt/data | tail -1)"
    
    # Check for temp directories
    if ls /mnt/data/mt_batch_* >/dev/null 2>&1; then
        echo "  Temp directories:"
        du -sh /mnt/data/mt_batch_* 2>/dev/null | while read size path; do
            echo "    $size: $path"
        done
    fi
fi

echo "  Root (/): $(df -h / | tail -1)"
echo ""

# Check memory usage
echo "Memory Usage:"
free -h | grep -E "Mem:|Swap:"

echo ""

# Check load average
echo "System Load:"
uptime

echo ""

# Check for recent log activity
echo "Recent Log Activity (last 5 minutes):"
find . -name "*.log" -mmin -5 -type f 2>/dev/null | head -3 | while read -r log_file; do
    echo "  $log_file:"
    tail -3 "$log_file" 2>/dev/null | sed 's/^/    /'
done

echo ""
echo "=== End Monitor Report ==="
