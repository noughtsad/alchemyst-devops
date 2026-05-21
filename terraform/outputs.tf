# =============================================================================
# outputs.tf — Useful outputs for connecting to the iii system
# =============================================================================

# -----------------------------------------------------------------------------
# IP Addresses
# -----------------------------------------------------------------------------
output "engine_public_ip" {
  description = "Public (ephemeral) IP of the engine VM"
  value       = google_compute_instance.engine.network_interface[0].access_config[0].nat_ip
}

output "engine_internal_ip" {
  description = "Internal IP of the engine VM in the public subnet"
  value       = google_compute_instance.engine.network_interface[0].network_ip
}

output "caller_internal_ip" {
  description = "Internal IP of the caller worker VM in the private subnet"
  value       = google_compute_instance.caller.network_interface[0].network_ip
}

output "inference_internal_ip" {
  description = "Internal IP of the inference worker VM in the private subnet"
  value       = google_compute_instance.inference.network_interface[0].network_ip
}

# -----------------------------------------------------------------------------
# SSH Commands
# -----------------------------------------------------------------------------
output "ssh_to_engine" {
  description = "SSH directly to the engine/bastion VM"
  value       = "ssh -i ~/.ssh/id_rsa devops@${google_compute_instance.engine.network_interface[0].access_config[0].nat_ip}"
}

output "ssh_to_caller_via_engine" {
  description = "SSH to the caller VM via engine as a jump host"
  value       = "ssh -J devops@${google_compute_instance.engine.network_interface[0].access_config[0].nat_ip} devops@${google_compute_instance.caller.network_interface[0].network_ip}"
}

output "ssh_to_inference_via_engine" {
  description = "SSH to the inference VM via engine as a jump host"
  value       = "ssh -J devops@${google_compute_instance.engine.network_interface[0].access_config[0].nat_ip} devops@${google_compute_instance.inference.network_interface[0].network_ip}"
}

# -----------------------------------------------------------------------------
# API Access
# -----------------------------------------------------------------------------
output "api_endpoint" {
  description = "URL of the iii API endpoint on the engine VM"
  value       = "http://${google_compute_instance.engine.network_interface[0].access_config[0].nat_ip}:3111/v1/chat/completions"
}

output "curl_test_command" {
  description = "Ready-to-use curl command to test the API endpoint"
  value       = <<-EOT
    curl -X POST http://${google_compute_instance.engine.network_interface[0].access_config[0].nat_ip}:3111/v1/chat/completions \
      -H "Content-Type: application/json" \
      -d '{"model": "iii", "messages": [{"role": "user", "content": "Hello, world!"}]}'
  EOT
}
