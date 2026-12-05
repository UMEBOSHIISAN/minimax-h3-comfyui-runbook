#!/bin/bash
# Sample GPU memory usage and track the peak while a generation runs.
#
# Usage:
#   ./vram_monitor.sh [work_dir] [interval_sec]
#   touch <work_dir>/vram_stop   # stop the monitor
#
# Writes:
#   <work_dir>/vram.log       one "epoch_seconds used_MiB" line per sample
#   <work_dir>/vram_peak.txt  peak used MiB so far (rewritten when it rises)
#
# Note: when looking for this process later, use a pattern that cannot match
# your own grep/pgrep command line, e.g.  pgrep -f 'vram_monitor[.]sh'
set -u
WORK_DIR="${1:-./run-output}"
INTERVAL="${2:-2}"
mkdir -p "$WORK_DIR"
rm -f "$WORK_DIR/vram_stop" "$WORK_DIR/vram_peak.txt"
: > "$WORK_DIR/vram.log"
max=0
while [ ! -f "$WORK_DIR/vram_stop" ]; do
  # Sum over all GPUs (one line per GPU), so multi-GPU hosts give one number.
  v=$(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits 2>/dev/null | awk '{s+=$1} END{if (NR) print s}')
  if [ -n "$v" ]; then
    echo "$(date +%s) $v" >> "$WORK_DIR/vram.log"
    if [ "$v" -gt "$max" ]; then
      max=$v
      echo "$max" > "$WORK_DIR/vram_peak.txt"
    fi
  fi
  sleep "$INTERVAL"
done
