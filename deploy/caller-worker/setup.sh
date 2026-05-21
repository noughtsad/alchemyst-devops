#!/usr/bin/env bash
# deploy/caller-worker/setup.sh
# Sets up the TypeScript caller worker on caller-vm (Ubuntu 22.04).
# Usage: sudo bash setup.sh <ENGINE_INTERNAL_IP>
set -euo pipefail

ENGINE_IP="${1:?Usage: $0 <ENGINE_INTERNAL_IP>}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKER_DIR=/opt/caller-worker

echo "=== [1/5] Updating system packages ==="
while fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1; do
  echo "Waiting for apt lock..."
  sleep 5
done
apt-get update -y
apt-get install -y curl wget

echo "=== [2/5] Installing Node.js 20 LTS ==="
curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
apt-get install -y nodejs
node --version
npm --version

echo "=== [3/5] Setting up worker directory ==="
mkdir -p "$WORKER_DIR/src"
# Source files placed by deploy-all.sh into /tmp/caller-worker-src/
cp /tmp/caller-worker-src/package.json  "$WORKER_DIR/"
cp /tmp/caller-worker-src/tsconfig.json "$WORKER_DIR/"
cp /tmp/caller-worker-src/src/worker.ts "$WORKER_DIR/src/"

echo "=== [4/5] Installing npm dependencies ==="
cd "$WORKER_DIR"
npm install

chown -R devops:devops "$WORKER_DIR"

echo "=== [5/5] Installing and starting systemd service ==="
# Replace placeholder with real engine IP
sed "s/ENGINE_INTERNAL_IP/${ENGINE_IP}/g" \
  "$SCRIPT_DIR/caller-worker.service" \
  > /etc/systemd/system/caller-worker.service

systemctl daemon-reload
systemctl enable caller-worker
systemctl restart caller-worker

echo ""
echo "✅ Caller worker started."
echo "   Connecting to engine at: ws://${ENGINE_IP}:49134"
echo "   Check logs: journalctl -u caller-worker -f"
