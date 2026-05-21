#!/usr/bin/env bash
# deploy/inference-worker/setup.sh
# Sets up the Python inference worker on inference-vm (Ubuntu 22.04).
# Usage: sudo bash setup.sh <ENGINE_INTERNAL_IP>
set -euo pipefail

ENGINE_IP="${1:?Usage: $0 <ENGINE_INTERNAL_IP>}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKER_DIR=/opt/inference-worker

echo "=== [1/6] Updating system packages ==="
while fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1; do
  echo "Waiting for apt lock..."
  sleep 5
done
apt-get update -y
apt-get install -y curl wget software-properties-common

echo "=== [2/6] Installing Python 3.11 ==="
add-apt-repository -y ppa:deadsnakes/ppa
apt-get update -y
apt-get install -y python3.11 python3.11-venv python3.11-dev python3-pip

echo "=== [3/6] Setting up worker directory ==="
mkdir -p "$WORKER_DIR"
# Copy source files (placed by deploy-all.sh into /tmp/inference-worker-src/)
cp /tmp/inference-worker-src/inference_worker.py "$WORKER_DIR/"
cp /tmp/inference-worker-src/requirements.txt    "$WORKER_DIR/"

echo "=== [4/6] Creating Python virtual environment and installing deps ==="
python3.11 -m venv "$WORKER_DIR/venv"
"$WORKER_DIR/venv/bin/pip" install --upgrade pip
"$WORKER_DIR/venv/bin/pip" install -r "$WORKER_DIR/requirements.txt"

echo "=== [5/6] Installing systemd service ==="
# Replace placeholder with real engine IP in the service file
sed "s/ENGINE_INTERNAL_IP/${ENGINE_IP}/g" \
  "$SCRIPT_DIR/inference-worker.service" \
  > /etc/systemd/system/inference-worker.service

chown -R devops:devops "$WORKER_DIR"
systemctl daemon-reload
systemctl enable inference-worker

echo "=== [6/6] Starting inference worker ==="
systemctl restart inference-worker

echo ""
echo "✅ Inference worker started."
echo "   Connecting to engine at: ws://${ENGINE_IP}:49134"
echo "   Note: First start downloads gemma-3-270m (~270 MB). Check logs:"
echo "   journalctl -u inference-worker -f"
