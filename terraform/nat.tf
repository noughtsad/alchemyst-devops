# =============================================================================
# nat.tf — Cloud Router and Cloud NAT for private subnet internet access
# =============================================================================

# -----------------------------------------------------------------------------
# Cloud Router — required by Cloud NAT
# -----------------------------------------------------------------------------
resource "google_compute_router" "iii_router" {
  name    = "iii-router"
  region  = var.region
  network = google_compute_network.iii_vpc.id

  description = "Cloud Router for iii NAT gateway"
}

# -----------------------------------------------------------------------------
# Cloud NAT — provides outbound internet for private subnet VMs
# Scoped to the private subnet only (LIST_OF_SUBNETWORKS mode)
# -----------------------------------------------------------------------------
resource "google_compute_router_nat" "iii_nat" {
  name   = "iii-nat"
  router = google_compute_router.iii_router.name
  region = google_compute_router.iii_router.region

  nat_ip_allocate_option             = "AUTO_ONLY"
  source_subnetwork_ip_ranges_to_nat = "LIST_OF_SUBNETWORKS"

  # Only the private subnet gets NAT — engine VM has its own external IP
  subnetwork {
    name                    = google_compute_subnetwork.private.id
    source_ip_ranges_to_nat = ["ALL_IP_RANGES"]
  }

  log_config {
    enable = true
    filter = "ERRORS_ONLY"
  }
}
