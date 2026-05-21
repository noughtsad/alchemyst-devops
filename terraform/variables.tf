# =============================================================================
# variables.tf — Input variables for the iii deployment
# =============================================================================

variable "project_id" {
  description = "The GCP project ID to deploy resources into"
  type        = string
  # No default — must be provided via tfvars or CLI
}

variable "region" {
  description = "GCP region for all regional resources"
  type        = string
  default     = "asia-south1"
}

variable "zone" {
  description = "GCP zone for compute instances"
  type        = string
  default     = "asia-south1-a"
}

variable "ssh_user" {
  description = "SSH username to provision on all VMs"
  type        = string
  default     = "devops"
}

variable "ssh_public_key" {
  description = "Contents of your SSH public key (e.g. ssh-rsa AAAA... user@host)"
  type        = string
  # No default — must be provided via tfvars or CLI
}
