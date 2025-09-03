#!/bin/bash
# Background runner script for MT pipeline

# Get current timestamp
TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
LOG_FILE="mt_batch_${TIMESTAMP}.log"

echo "Starting MT Pipeline in background..."
echo "Log file: $LOG_FILE"
echo "Process will continue even if you close this terminal."
echo ""

# Run with nohup and comprehensive logging
nohup ./scripts/run_mt_batch.sh "$@" > "$LOG_FILE" 2>&1 &

# Get the process ID
PID=$!
echo "Background process started with PID: $PID"
echo "Monitor progress with: tail -f $LOG_FILE"
echo "Check if running with: ps -p $PID"
echo "Kill if needed with: kill $PID"
echo ""
echo "Job submitted successfully!"
