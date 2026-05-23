# Distributed iii Inference — DevOps Assignment

Deploy the `quickstart` LLM inference project across multiple GCP VMs in a private subnet, wired together over RPC via the [iii framework](https://iii.dev/docs), and exposed through a JSON HTTP API.

---

## ⚡ Live Demo — Test Right Now

The infrastructure is **currently deployed** on GCP (`asia-south1-a`). You can hit the live endpoint immediately:

```bash
curl -X POST http://35.244.27.142:3111/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{"messages": [{"role": "user", "content": "What is quantum computing?"}]}'
```

**Sample response:**

```json
{"result":{"response":"Quantum computing uses qubits that can exist as both 0 and 1 simultaneously, allowing it to solve complex problems faster than classical computers. Unlike classical bits, which are either 0 or 1, quantum bits (qubits) enable parallel processing, making quantum computers highly efficient for specific tasks like cryptography or optimization. However, building and maintaining qubits remains challenging due to quantum errors and decoherence."}}
```

> **Note:** If the endpoint is unavailable (GCP billing paused, etc.), follow the [Redeploy from Scratch](#redeploy-from-scratch) steps below to spin up a fresh stack.

---

## Architecture

```
                        ┌──────────────────────────────────────────────────────┐
                        │               GCP VPC: iii-vpc (10.0.0.0/16)         │
                        │                                                      │
  Internet              │   ┌──── Public Subnet: 10.0.1.0/24 ─────────────┐   │
      │                 │   │                                              │   │
      │  POST :3111     │   │   ┌──────────────────────────────────┐       │   │
      └─────────────────┼───┼──▶│  engine-vm  (e2-small)           │       │   │
                        │   │   │  Public IP: <ENGINE_PUBLIC_IP>   │       │   │
                        │   │   │                                  │       │   │
                        │   │   │  • iii engine binary             │       │   │
                        │   │   │  • iii-http   :3111  (public)   │       │   │
                        │   │   │  • WebSocket  :49134 (internal) │       │   │
                        │   │   └────────────┬─────────────────────┘       │   │
                        │   └────────────────┼────────────────────────────┘   │
                        │                   │ ws://10.0.1.x:49134             │
                        │   ┌──── Private Subnet: 10.0.2.0/24 ───────────┐   │
                        │   │               │                              │   │
                        │   │   ┌───────────┴──────┐  ┌────────────────┐  │   │
                        │   │   │  caller-vm        │  │ inference-vm   │  │   │
                        │   │   │  (e2-small)       │  │ (e2-medium)    │  │   │
                        │   │   │  No public IP     │  │ No public IP   │  │   │
                        │   │   │                   │  │                │  │   │
                        │   │   │  caller-worker    │  │ inference-     │  │   │
                        │   │   │  (TypeScript)     │  │ worker(Python) │  │   │
                        │   │   └──────────────────-┘  └────────────────┘  │   │
                        │   │              Cloud NAT (outbound only)        │   │
                        │   └──────────────────────────────────────────────┘   │
                        └──────────────────────────────────────────────────────┘
```

### RPC Call Flow

```
Client
  │  HTTP POST /v1/chat/completions  (JSON body: {messages: [...]})
  ▼
engine-vm :3111  (iii-http module)
  │  routes to registered HTTP trigger
  ▼
caller-worker  →  http::run_inference_over_http
  │  RPC call via engine WebSocket
  ▼
caller-worker  →  inference::get_response
  │  RPC call via engine WebSocket
  ▼
inference-worker  →  inference::run_inference
  │  loads gemma-3-270m (GGUF Q8), runs transformers pipeline
  ▼
model output returned up the chain
  │
  ▼
HTTP 200  { "result": { ... model response ... } }
```

| VM | Role | Machine | Subnet | Public IP |
|---|---|---|---|---|
| `engine-vm` | iii Engine + API Gateway | e2-small | public (10.0.1.x) | ✅ Yes |
| `caller-vm` | caller-worker (TypeScript) | e2-small | private (10.0.2.x) | ❌ No |
| `inference-vm` | inference-worker (Python) | e2-medium | private (10.0.2.x) | ❌ No |

---

## Prerequisites

Install these tools on your local machine:

```bash
# 1. Terraform >= 1.5
# https://developer.hashicorp.com/terraform/install
terraform --version

# 2. Google Cloud CLI
# https://cloud.google.com/sdk/docs/install
gcloud --version

# 3. SSH key pair (if you don't have one)
ssh-keygen -t rsa -b 4096 -f ~/.ssh/id_rsa -N ""
```

You also need a **GCP account** with billing enabled. Sign up at https://cloud.google.com to get $300 free credits.

---

## Redeploy from Scratch

### Step 1 — GCP Setup

```bash
# Login to GCP
gcloud auth login
gcloud auth application-default login

# Create a new project (or use existing)
gcloud projects create iii-devops-assignment --name="iii DevOps"

# Set it as default
gcloud config set project iii-devops-assignment

# Enable required APIs
gcloud services enable compute.googleapis.com \
  cloudresourcemanager.googleapis.com \
  iam.googleapis.com
```

### Step 2 — Configure Terraform

```bash
cd terraform/

# Copy the example vars file
cp terraform.tfvars.example terraform.tfvars

# Edit terraform.tfvars with your values:
#   project_id    = "iii-devops-assignment"
#   ssh_public_key = "<contents of ~/.ssh/id_rsa.pub>"
nano terraform.tfvars
```

### Step 3 — Provision Infrastructure

```bash
# Initialise providers
terraform init

# Preview what will be created
terraform plan

# Apply (takes ~2 minutes)
terraform apply

# Note the outputs — you'll need them:
#   engine_public_ip      = "x.x.x.x"
#   engine_internal_ip    = "10.0.1.x"
#   caller_internal_ip    = "10.0.2.x"
#   inference_internal_ip = "10.0.2.x"
```

### Step 4 — Deploy Workers

```bash
cd ../deploy/

# Make scripts executable
chmod +x deploy-all.sh engine/setup.sh caller-worker/setup.sh inference-worker/setup.sh

# Run the master deploy script
# It reads Terraform outputs automatically
./deploy-all.sh
```

This script will:
1. SSH into `engine-vm` and start the iii engine
2. SSH into `caller-vm` (via engine as jump host) and start the TypeScript worker
3. SSH into `inference-vm` (via engine as jump host) and start the Python worker + download the model
4. Run a smoke-test curl to confirm the full pipeline works

> **Note:** The inference setup downloads `gemma-3-270m-Q8_0.gguf` (~270MB) and installs PyTorch. First-run can take **5–10 minutes**.

### Step 5 — Test the API

If you used an existing deployment, substitute the IP from Terraform outputs. If you deployed fresh:

```bash
# Get the engine IP from Terraform outputs
ENGINE_IP=$(cd terraform && terraform output -raw engine_public_ip)

curl -X POST http://${ENGINE_IP}:3111/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{"messages": [{"role": "user", "content": "What is quantum computing?"}]}'
```

**Sample Response:**

```json
{"result":{"response":"Quantum computing uses qubits that can exist as both 0 and 1 simultaneously, allowing it to solve complex problems faster than classical computers. Unlike classical bits, which are either 0 or 1, quantum bits (qubits) enable parallel processing, making quantum computers highly efficient for specific tasks like cryptography or optimization. However, building and maintaining qubits remains challenging due to quantum errors and decoherence."}}
```

---

## SSH Debugging

```bash
ENGINE_IP=$(cd terraform && terraform output -raw engine_public_ip)
CALLER_IP=$(cd terraform && terraform output -raw caller_internal_ip)
INFERENCE_IP=$(cd terraform && terraform output -raw inference_internal_ip)

# SSH into engine (public)
ssh -i ~/.ssh/id_rsa devops@${ENGINE_IP}

# SSH into caller-vm (via engine jump host)
ssh -i ~/.ssh/id_rsa -J devops@${ENGINE_IP} devops@${CALLER_IP}

# SSH into inference-vm (via engine jump host)
ssh -i ~/.ssh/id_rsa -J devops@${ENGINE_IP} devops@${INFERENCE_IP}

# Check service status on any VM
systemctl status iii-engine
systemctl status caller-worker
systemctl status inference-worker

# Tail logs
journalctl -u iii-engine -f
journalctl -u inference-worker -f
journalctl -u caller-worker -f
```

---

## Teardown

```bash
cd terraform/
terraform destroy
```

This removes all VMs, the VPC, subnets, NAT gateway, and firewall rules. No lingering charges.

---

## Project Structure

```
devops/
├── quickstart/                    # Original iii project (workers source code)
│   ├── workers/
│   │   ├── inference-worker/      # Python worker — runs gemma-3-270m
│   │   └── caller-worker/         # TypeScript worker — HTTP trigger + RPC fan-out
│   └── config.yaml                # Local dev config (not used in production)
├── terraform/                     # Infrastructure-as-Code (GCP)
│   ├── main.tf                    # Provider config
│   ├── variables.tf               # Input variables
│   ├── vpc.tf                     # VPC, subnets, firewall rules
│   ├── nat.tf                     # Cloud Router + Cloud NAT
│   ├── compute.tf                 # 3 VM instances
│   ├── outputs.tf                 # IP addresses, SSH/curl commands
│   └── terraform.tfvars.example   # Variable template
├── deploy/                        # Deployment automation
│   ├── engine/
│   │   ├── setup.sh               # Installs iii engine on engine-vm
│   │   ├── config.yaml            # Production engine config
│   │   └── iii-engine.service     # systemd unit
│   ├── caller-worker/
│   │   ├── setup.sh               # Installs Node.js + caller-worker
│   │   └── caller-worker.service  # systemd unit
│   ├── inference-worker/
│   │   ├── setup.sh               # Installs Python + inference-worker + model
│   │   └── inference-worker.service # systemd unit
│   └── deploy-all.sh              # Master deploy orchestrator
├── README.md                      # This file
└── WRITEUP.md                     # Production hardening & scaling discussion
```
