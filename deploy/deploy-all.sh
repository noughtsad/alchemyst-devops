#!/usr/bin/env bash
# deploy/deploy-all.sh
# Master orchestration script — provisions all services across all 3 VMs.
# Prerequisites:
#   - terraform apply has been run in ../terraform/
#   - SSH key is at ~/.ssh/id_rsa (or set SSH_KEY env var)
#   - Run from the repo root (devops/) or from deploy/
set -euo pipefail

# ─── Configuration ────────────────────────────────────────────────────────────
SSH_KEY="${SSH_KEY:-$HOME/.ssh/id_rsa}"
SSH_USER="${SSH_USER:-devops}"
SSH_OPTS="-i ${SSH_KEY} -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=30"

# Resolve paths relative to this script
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
TF_DIR="${REPO_ROOT}/terraform"

# ─── Read Terraform outputs ───────────────────────────────────────────────────
echo "=== Reading Terraform outputs ==="
if ! command -v terraform &>/dev/null; then
  echo "ERROR: terraform not found in PATH. Install Terraform first." >&2
  exit 1
fi

ENGINE_PUBLIC_IP=$(cd "$TF_DIR" && terraform output -raw engine_public_ip)
ENGINE_INTERNAL_IP=$(cd "$TF_DIR" && terraform output -raw engine_internal_ip)
CALLER_IP=$(cd "$TF_DIR" && terraform output -raw caller_internal_ip)
INFERENCE_IP=$(cd "$TF_DIR" && terraform output -raw inference_internal_ip)

echo "  Engine public IP  : $ENGINE_PUBLIC_IP"
echo "  Engine internal IP: $ENGINE_INTERNAL_IP"
echo "  Caller VM IP      : $CALLER_IP"
echo "  Inference VM IP   : $INFERENCE_IP"
echo ""

# Helpers ─────────────────────────────────────────────────────────────────────
ssh_engine()    { ssh $SSH_OPTS "${SSH_USER}@${ENGINE_PUBLIC_IP}" "$@"; }
scp_engine()    { scp -r $SSH_OPTS "$@" "${SSH_USER}@${ENGINE_PUBLIC_IP}:"; }

# Jump-host SSH/SCP through engine to private VMs
ssh_caller()    { ssh $SSH_OPTS -J "${SSH_USER}@${ENGINE_PUBLIC_IP}" "${SSH_USER}@${CALLER_IP}" "$@"; }
ssh_inference() { ssh $SSH_OPTS -J "${SSH_USER}@${ENGINE_PUBLIC_IP}" "${SSH_USER}@${INFERENCE_IP}" "$@"; }

scp_via_engine() {
  # $1 = local src, $2 = remote dest VM IP, $3 = remote path
  local src="$1" dest_ip="$2" dest_path="$3"
  scp -r $SSH_OPTS -J "${SSH_USER}@${ENGINE_PUBLIC_IP}" "$src" "${SSH_USER}@${dest_ip}:${dest_path}"
}

# ─── STEP 1: Deploy Engine ────────────────────────────────────────────────────
echo "================================================================"
echo "STEP 1: Deploying iii engine to engine-vm (${ENGINE_PUBLIC_IP})"
echo "================================================================"

# Wait until VM is reachable
echo "Waiting for engine-vm SSH to be ready..."
until ssh $SSH_OPTS "${SSH_USER}@${ENGINE_PUBLIC_IP}" exit 2>/dev/null; do
  echo "  Not ready yet, retrying in 10s..."
  sleep 10
done

# Upload engine setup files
ssh_engine "mkdir -p /tmp/engine-setup"
scp -r $SSH_OPTS "${SCRIPT_DIR}/engine/." "${SSH_USER}@${ENGINE_PUBLIC_IP}:/tmp/engine-setup/"

# Run setup
ssh_engine "sudo bash /tmp/engine-setup/setup.sh"

echo "Waiting 5s for engine to fully start..."
sleep 5
echo ""

# ─── STEP 2: Deploy Caller Worker ────────────────────────────────────────────
echo "================================================================"
echo "STEP 2: Deploying caller-worker to caller-vm (${CALLER_IP})"
echo "================================================================"

# Wait for caller-vm to be reachable via jump
echo "Waiting for caller-vm SSH (via engine jump)..."
until ssh_caller exit 2>/dev/null; do
  echo "  Not ready yet, retrying in 10s..."
  sleep 10
done

# Ship caller-worker source
tar -czf /tmp/caller-worker-src.tar.gz \
  -C "${REPO_ROOT}/quickstart/workers/caller-worker" \
  package.json tsconfig.json src/
scp $SSH_OPTS -J "${SSH_USER}@${ENGINE_PUBLIC_IP}" /tmp/caller-worker-src.tar.gz "${SSH_USER}@${CALLER_IP}:/tmp/"
ssh_caller "mkdir -p /tmp/caller-worker-src && tar -xzf /tmp/caller-worker-src.tar.gz -C /tmp/caller-worker-src"

# Ship deploy scripts
tar -czf /tmp/caller-deploy.tar.gz \
  -C "${SCRIPT_DIR}/caller-worker" .
scp $SSH_OPTS -J "${SSH_USER}@${ENGINE_PUBLIC_IP}" /tmp/caller-deploy.tar.gz "${SSH_USER}@${CALLER_IP}:/tmp/"
ssh_caller "mkdir -p /tmp/caller-setup && tar -xzf /tmp/caller-deploy.tar.gz -C /tmp/caller-setup"

# Run setup
ssh_caller "sudo bash /tmp/caller-setup/setup.sh ${ENGINE_INTERNAL_IP}"
echo ""

# ─── STEP 3: Deploy Inference Worker ─────────────────────────────────────────
echo "================================================================"
echo "STEP 3: Deploying inference-worker to inference-vm (${INFERENCE_IP})"
echo "================================================================"

echo "Waiting for inference-vm SSH (via engine jump)..."
until ssh_inference exit 2>/dev/null; do
  echo "  Not ready yet, retrying in 10s..."
  sleep 10
done

# Ship inference-worker source
tar -czf /tmp/inference-worker-src.tar.gz \
  -C "${REPO_ROOT}/quickstart/workers/inference-worker" \
  inference_worker.py requirements.txt
scp $SSH_OPTS -J "${SSH_USER}@${ENGINE_PUBLIC_IP}" /tmp/inference-worker-src.tar.gz "${SSH_USER}@${INFERENCE_IP}:/tmp/"
ssh_inference "mkdir -p /tmp/inference-worker-src && tar -xzf /tmp/inference-worker-src.tar.gz -C /tmp/inference-worker-src"

# Ship deploy scripts
tar -czf /tmp/inference-deploy.tar.gz \
  -C "${SCRIPT_DIR}/inference-worker" .
scp $SSH_OPTS -J "${SSH_USER}@${ENGINE_PUBLIC_IP}" /tmp/inference-deploy.tar.gz "${SSH_USER}@${INFERENCE_IP}:/tmp/"
ssh_inference "mkdir -p /tmp/inference-setup && tar -xzf /tmp/inference-deploy.tar.gz -C /tmp/inference-setup"

# Run setup (this takes a while — downloads model on first run)
echo "Note: inference setup installs PyTorch and downloads the model. May take 5–10 minutes."
ssh_inference "sudo bash /tmp/inference-setup/setup.sh ${ENGINE_INTERNAL_IP}"
echo ""

# ─── STEP 4: Smoke Test ───────────────────────────────────────────────────────
echo "================================================================"
echo "STEP 4: Smoke test"
echo "================================================================"

echo "Waiting 60s for workers to connect and model to load..."
sleep 60

echo "Sending test request to http://${ENGINE_PUBLIC_IP}:3111/v1/chat/completions"
RESPONSE=$(curl -sf -X POST "http://${ENGINE_PUBLIC_IP}:3111/v1/chat/completions" \
  -H "Content-Type: application/json" \
  -d '{"messages": [{"role": "user", "content": "Say hello in one sentence."}]}' \
  || echo "CURL_FAILED")

if [[ "$RESPONSE" == "CURL_FAILED" ]]; then
  echo "⚠️  Smoke test failed. Workers may still be initialising."
  echo "   Check engine logs:    ssh ${SSH_USER}@${ENGINE_PUBLIC_IP} 'journalctl -u iii-engine -n 50'"
  echo "   Check caller logs:    ssh -J ${SSH_USER}@${ENGINE_PUBLIC_IP} ${SSH_USER}@${CALLER_IP} 'journalctl -u caller-worker -n 50'"
  echo "   Check inference logs: ssh -J ${SSH_USER}@${ENGINE_PUBLIC_IP} ${SSH_USER}@${INFERENCE_IP} 'journalctl -u inference-worker -n 50'"
else
  echo "✅ Smoke test passed!"
  echo "Response:"
  echo "$RESPONSE"
fi

echo ""
echo "================================================================"
echo "🚀 Deployment complete!"
echo "================================================================"
echo ""
echo "  API endpoint: http://${ENGINE_PUBLIC_IP}:3111/v1/chat/completions"
echo ""
echo "  curl -X POST http://${ENGINE_PUBLIC_IP}:3111/v1/chat/completions \\"
echo "    -H 'Content-Type: application/json' \\"
echo "    -d '{\"messages\": [{\"role\": \"user\", \"content\": \"Hello!\"}]}'"
echo ""
echo "  SSH to engine:    ssh -i ${SSH_KEY} ${SSH_USER}@${ENGINE_PUBLIC_IP}"
echo "  SSH to caller:    ssh -i ${SSH_KEY} -J ${SSH_USER}@${ENGINE_PUBLIC_IP} ${SSH_USER}@${CALLER_IP}"
echo "  SSH to inference: ssh -i ${SSH_KEY} -J ${SSH_USER}@${ENGINE_PUBLIC_IP} ${SSH_USER}@${INFERENCE_IP}"
echo ""
echo "  Teardown: cd ${TF_DIR} && terraform destroy"
