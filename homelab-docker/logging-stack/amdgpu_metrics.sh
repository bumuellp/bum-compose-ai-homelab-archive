#!/bin/bash

# 1. USE ABSOLUTE PATHS!
DIR="/opt/stacks/logging-stack/textfile"
FILE="$DIR/amdgpu.prom"

# Ensure the directory actually exists
mkdir -p "$DIR"

# 2. GET METRICS FROM RADEONTOP
# Runs radeontop silently in the background for exactly 1 line of output
STATS=$(radeontop -d - -l 1 2>/dev/null)

# Extract the Megabyte values using grep and awk, default to 0 if it fails
VRAM_MB=$(echo "$STATS" | grep -o 'vram [0-9.]*% [0-9.]*mb' | awk '{print $3}' | sed 's/mb//' || echo "0")
GTT_MB=$(echo "$STATS" | grep -o 'gtt [0-9.]*% [0-9.]*mb' | awk '{print $3}' | sed 's/mb//' || echo "0")
GPU_BUSY=$(echo "$STATS" | grep -o 'gpu [0-9.]*%' | awk '{print $2}' | sed 's/%//' || echo "0")

# 3. CONVERT MB TO BYTES FOR GRAFANA
# We use awk here because bash cannot do math with decimal points
VRAM_BYTES=$(awk "BEGIN {print int($VRAM_MB * 1048576)}")
GTT_BYTES=$(awk "BEGIN {print int($GTT_MB * 1048576)}")

# 4. WRITE THE PROMETHEUS FILE
cat <<EOF >"$FILE.tmp"
# HELP amdgpu_vram_used_bytes VRAM used by the AMD iGPU
# TYPE amdgpu_vram_used_bytes gauge
amdgpu_vram_used_bytes $VRAM_BYTES
# HELP amdgpu_gtt_used_bytes GTT (System RAM) used by the AMD iGPU
# TYPE amdgpu_gtt_used_bytes gauge
amdgpu_gtt_used_bytes $GTT_BYTES
# HELP amdgpu_busy_percent GPU Core utilization percentage
# TYPE amdgpu_busy_percent gauge
amdgpu_busy_percent $GPU_BUSY
EOF

# Atomically move the file and grant read permissions to Docker
mv "$FILE.tmp" "$FILE"
chmod 644 "$FILE"
