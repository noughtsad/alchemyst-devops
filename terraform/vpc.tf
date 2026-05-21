# =============================================================================
# vpc.tf — VPC, subnets, and firewall rules for the iii system
# =============================================================================

# -----------------------------------------------------------------------------
# VPC Network — custom mode (no auto-created subnets)
# -----------------------------------------------------------------------------
resource "google_compute_network" "iii_vpc" {
  name                    = "iii-vpc"
  auto_create_subnetworks = false
  description             = "Custom VPC for iii distributed worker system"
}

# -----------------------------------------------------------------------------
# Public Subnet — hosts the engine VM with external access
# CIDR: 10.0.1.0/24
# -----------------------------------------------------------------------------
resource "google_compute_subnetwork" "public" {
  name                     = "iii-public-subnet"
  ip_cidr_range            = "10.0.1.0/24"
  region                   = var.region
  network                  = google_compute_network.iii_vpc.id
  private_ip_google_access = true
  description              = "Public subnet for engine VM (external-facing)"
}

# -----------------------------------------------------------------------------
# Private Subnet — hosts caller and inference worker VMs (no external IPs)
# CIDR: 10.0.2.0/24
# -----------------------------------------------------------------------------
resource "google_compute_subnetwork" "private" {
  name                     = "iii-private-subnet"
  ip_cidr_range            = "10.0.2.0/24"
  region                   = var.region
  network                  = google_compute_network.iii_vpc.id
  private_ip_google_access = true
  description              = "Private subnet for worker VMs (no external IP)"
}

# =============================================================================
# Firewall Rules
# =============================================================================

# 1. Allow HTTP traffic on port 3111 (API endpoint) from the internet
resource "google_compute_firewall" "allow_http" {
  name    = "iii-allow-http"
  network = google_compute_network.iii_vpc.id

  description = "Allow inbound TCP 3111 to engine VMs (API endpoint)"
  direction   = "INGRESS"
  priority    = 1000

  allow {
    protocol = "tcp"
    ports    = ["3111"]
  }

  source_ranges = ["0.0.0.0/0"]
  target_tags   = ["engine"]
}

# 2. Allow SSH from the internet to engine VM (bastion)
resource "google_compute_firewall" "allow_ssh_external" {
  name    = "iii-allow-ssh-external"
  network = google_compute_network.iii_vpc.id

  description = "Allow inbound SSH to engine VM (bastion host)"
  direction   = "INGRESS"
  priority    = 1000

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  source_ranges = ["0.0.0.0/0"]
  target_tags   = ["engine"]
}

# 3. Allow ALL internal communication across the VPC (10.0.0.0/16)
#    Covers inter-VM traffic including WebSocket port 49134
resource "google_compute_firewall" "allow_internal" {
  name    = "iii-allow-internal"
  network = google_compute_network.iii_vpc.id

  description = "Allow all internal traffic within the VPC (covers WS port 49134)"
  direction   = "INGRESS"
  priority    = 1000

  allow {
    protocol = "all"
  }

  source_ranges = ["10.0.0.0/16"]
}

# 4. Allow SSH via GCP Identity-Aware Proxy (IAP) to all VMs
resource "google_compute_firewall" "allow_iap_ssh" {
  name    = "iii-allow-iap-ssh"
  network = google_compute_network.iii_vpc.id

  description = "Allow SSH from GCP IAP tunnel range to all instances"
  direction   = "INGRESS"
  priority    = 1000

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  source_ranges = ["35.235.240.0/20"]
}

# 5. Allow GCP health check probes (optional, for future load balancer use)
resource "google_compute_firewall" "allow_health_check" {
  name    = "iii-allow-health-check"
  network = google_compute_network.iii_vpc.id

  description = "Allow GCP health check probes from known ranges"
  direction   = "INGRESS"
  priority    = 1000

  allow {
    protocol = "tcp"
  }

  source_ranges = [
    "130.211.0.0/22",
    "35.191.0.0/16",
  ]
}
