# Production Hardening & Scaling Writeup

## What I Would Harden Before Putting This in Production

### 1. TLS / HTTPS on the Public Endpoint

Right now the HTTP API runs on plain `http://`. In production every byte between the client and the engine must be encrypted. The cleanest path on GCP is:

- Put a **GCP HTTPS Load Balancer** in front of `engine-vm`, attach a Google-managed SSL certificate, and terminate TLS at the load balancer.
- The load balancer forwards to the engine on port 3111 over the internal network — so worker-to-engine WebSocket traffic stays inside the VPC and is never on the public internet.
- Alternatively, terminate TLS directly on the VM using **nginx** or **Caddy** as a reverse proxy in front of port 3111.

### 2. Authentication & Authorisation on the API

The `/v1/chat/completions` endpoint is currently open to anyone who can reach port 3111. At minimum, before any external exposure:

- Add **API key authentication** — an `Authorization: Bearer <key>` header check either in the `http::run_inference_over_http` function or in an nginx `auth_request` upstream.
- Rotate keys via **GCP Secret Manager** rather than hard-coding them in environment variables.
- For multi-tenant use, add **JWT validation** with short-lived tokens issued by Cloud IAP or a custom auth service.

### 3. Restrict SSH Access

The current firewall opens SSH (port 22) from `0.0.0.0/0` to the engine VM. That's fine for a quick demo but dangerous in production:

- **Remove the public SSH rule entirely** and rely on [GCP IAP TCP tunnelling](https://cloud.google.com/iap/docs/using-tcp-forwarding): `gcloud compute ssh engine-vm --tunnel-through-iap`. This requires no open SSH port at all on the firewall.
- Disable password authentication in `sshd_config`; keys only.
- Restrict `iii-allow-iap-ssh` to `35.235.240.0/20` only (already done in the Terraform), and remove `iii-allow-ssh-external`.

### 4. Least-Privilege Service Accounts

All VMs currently use the default compute service account with the `cloud-platform` scope — that is far too broad. In production:

- Create a **dedicated service account** for each VM with only the IAM roles it actually needs (e.g., `roles/logging.logWriter`, `roles/monitoring.metricWriter`).
- Remove all interactive scopes.

### 5. Observability & Alerting

- Export iii engine telemetry (already configured via `iii-observability`) to **Cloud Monitoring / Grafana** using an OTLP exporter instead of the in-memory exporter.
- Set up alerting on:
  - Worker disconnect events (engine loses a WebSocket connection)
  - HTTP 5xx rate on port 3111
  - Inference latency p95 > threshold
  - VM CPU / memory saturation on `inference-vm`
- Enable **Cloud Logging** for all systemd journal output so logs are queryable from the console.

### 6. Persistent & Replicated State

The `iii-state` module uses a local file-based KV store at `/opt/iii/data/state_store.db`. If `engine-vm` is replaced, that state is lost. For production:

- Mount a **persistent disk** (or use Cloud Filestore / Spanner) so state survives VM replacement.
- Or switch the state adapter to an external store (Postgres, Redis) that lives outside the VM.

### 7. Dependency Pinning

- Pin `iii-sdk` version (already `0.11.0` in both workers, good).
- Pin the engine container/binary version to the same minor (`0.11.x`) — mismatches can cause silent protocol errors.
- Pin Python / Node.js versions using `.python-version` / `.nvmrc` files and enforce them in CI.

### 8. Secrets — No Env-Vars in Plain Text

If API keys or database passwords are added later, never put them in systemd `Environment=` lines (they show up in `systemctl show`). Use:

```bash
# systemd EnvironmentFile pointing to a file with 0600 permissions
EnvironmentFile=/etc/iii/secrets.env
```

Or fetch from GCP Secret Manager at startup via the startup script.

---

## What I Would Do Differently if the Model Were 100× Larger

A 100× larger model (~27B parameters at Q8) would be ~27 GB of weights, require 30–40 GB of GPU VRAM to serve, and take minutes to load.

### 1. GPU Instances

Switch `inference-vm` from `e2-medium` to a GPU instance:

- **GCP `n1-standard-8` + NVIDIA A100 (40GB)** for a single-GPU setup — fits 27B Q8 comfortably.
- **`a3-highgpu-8g` (8× H100)** for even larger models via tensor parallelism.

The inference worker code would switch from `transformers` CPU inference to a high-throughput serving framework.

### 2. Dedicated Inference Serving Framework

Replace the current `transformers` generate loop with a production inference server:

- **[vLLM](https://github.com/vllm-project/vllm)** — PagedAttention, continuous batching, very high throughput, OpenAI-compatible API.
- **[Ollama](https://ollama.com)** — Simpler, great for GGUF models, built-in REST API.
- **[TGI (Text Generation Inference)](https://github.com/huggingface/text-generation-inference)** — Hugging Face's production server.

The `inference-worker` would become a thin adapter that calls the local vLLM REST API, keeping the iii RPC interface the same.

### 3. Request Queuing & Backpressure

A large model might take 30–60 seconds per inference call. Without queuing, concurrent requests pile up and the caller-worker's RPC calls time out.

- Switch `iii-queue` adapter from `builtin` to **Redis** for persistence and visibility.
- The `caller-worker` enqueues requests; a pool of inference workers dequeues them.
- Add a backpressure signal (queue depth metric) to the HTTP layer — return HTTP 429 when queue is full rather than silently timing out.

### 4. Horizontal Scaling of the Inference Tier

- Run **multiple `inference-vm` replicas** (each with its own GPU), all connected to the same engine.
- The engine's built-in queue distributes `inference::run_inference` calls across all connected inference workers automatically — no load balancer needed at the worker level.
- Use a **GCP Managed Instance Group** with a GPU instance template for autoscaling based on queue depth.

### 5. Model Sharding for Very Large Models

If the model exceeds a single GPU's VRAM (e.g., 70B+):

- Use **tensor parallelism** with vLLM's `--tensor-parallel-size N` across multiple GPUs on the same host, or pipeline parallelism across hosts using **Ray Serve**.
- Each inference-worker node runs a vLLM shard; the iii `inference-worker` wraps the shard.

### 6. Response Caching

For repeated or similar prompts (common in production LLM workloads):

- Add a **semantic cache** layer (e.g., Redis with embeddings similarity search via [GPTCache](https://github.com/zilliztech/GPTCache)).
- Cache exact-match responses in `iii-state` with a TTL.
- Cache hit rate of even 10–20% dramatically reduces GPU load.

### 7. Cost Control

- Use **GCP Spot/Preemptible GPU instances** for the inference tier — 60–80% cheaper. The queue ensures in-flight requests are retried on preemption.
- Schedule scale-to-zero during off-peak hours using Cloud Scheduler + GCP Instance Groups.
- Monitor GPU utilisation and right-size — an underutilised A100 is very expensive.

### 8. Multi-Region & Latency

With a 27B model, inference latency alone is 5–30 seconds — geographic latency of the network hop becomes less significant. However, for users globally:

- Deploy an engine + inference cluster in each region (e.g., `asia-south1` and `us-central1`).
- Use a **Global HTTPS Load Balancer** to route clients to the nearest engine.
- Replicate state (user history, running conversation) via a globally consistent database (Spanner or Firestore).
