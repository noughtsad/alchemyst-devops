#!/usr/bin/env bash
# deploy/engine/setup.sh
# Sets up the iii engine on the engine-vm (Ubuntu 22.04).
# Run as: sudo bash setup.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "=== [1/5] Updating system packages ==="
# Wait for apt lock to be released (cloud-init might be running)
while fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1; do
  echo "Waiting for apt lock..."
  sleep 5
done
apt-get update -y
apt-get install -y curl wget unzip

echo "=== [2/5] Installing iii CLI ==="
export HOME=/home/devops
curl -fsSL https://install.iii.dev/iii/main/install.sh | bash

# Make iii available system-wide
if [ -f "/home/devops/.local/bin/iii" ]; then
  III_BIN="/home/devops/.local/bin/iii"
  ln -sf "$III_BIN" /usr/local/bin/iii
elif [ -f "/home/devops/.iii/bin/iii" ]; then
  III_BIN="/home/devops/.iii/bin/iii"
  ln -sf "$III_BIN" /usr/local/bin/iii
elif [ -f "/usr/local/bin/iii" ]; then
  III_BIN="/usr/local/bin/iii"
fi
export PATH="/usr/local/bin:$PATH"

echo "iii installed at: $III_BIN"
iii --version

echo "=== [3/5] Setting up /opt/iii directory ==="
mkdir -p /opt/iii/data
cp "$SCRIPT_DIR/config.yaml" /opt/iii/config.yaml
chown -R devops:devops /opt/iii

echo "=== [4/5] Installing systemd service ==="
cp "$SCRIPT_DIR/iii-engine.service" /etc/systemd/system/iii-engine.service
systemctl daemon-reload
systemctl enable iii-engine

echo "=== [5/5] Starting iii engine ==="
systemctl restart iii-engine
sleep 3
systemctl status iii-engine --no-pager

echo ""
echo "✅ iii engine is running."
echo "   HTTP API:  http://$(hostname -I | awk '{print $1}'):3111"
echo "   WebSocket: ws://$(hostname -I | awk '{print $1}'):49134"
