# =============================================================================
# compute.tf — Compute instances for the iii distributed worker system
# =============================================================================

# -----------------------------------------------------------------------------
# VM 1: engine-vm
# Role:    API engine / bastion host (public-facing)
# Subnet:  Public (10.0.1.0/24)
# Machine: e2-small (2 vCPU, 2 GB RAM)
# Disk:    20 GB pd-balanced, Ubuntu 22.04 LTS
# -----------------------------------------------------------------------------
resource "google_compute_instance" "engine" {
  name         = "engine-vm"
  machine_type = "e2-small"
  zone         = var.zone

  tags = ["engine", "public"]

  labels = {
    role    = "engine"
    project = "iii-devops"
  }

  boot_disk {
    initialize_params {
      image = "ubuntu-os-cloud/ubuntu-2204-lts"
      size  = 20
      type  = "pd-balanced"
    }
  }

  network_interface {
    subnetwork = google_compute_subnetwork.public.id

    # Ephemeral external IP for public access
    access_config {
      // Ephemeral public IP
    }
  }

  metadata = {
    ssh-keys = "${var.ssh_user}:${var.ssh_public_key}"
  }

  service_account {
    scopes = ["cloud-platform"]
  }

  # Ensure network is ready before creating instances
  depends_on = [
    google_compute_network.iii_vpc,
    google_compute_subnetwork.public,
  ]
}

# -----------------------------------------------------------------------------
# VM 2: caller-vm
# Role:    Caller worker (private, no external IP)
# Subnet:  Private (10.0.2.0/24)
# Machine: e2-small (2 vCPU, 2 GB RAM — enough for Node.js)
# Disk:    15 GB pd-balanced, Ubuntu 22.04 LTS
# -----------------------------------------------------------------------------
resource "google_compute_instance" "caller" {
  name         = "caller-vm"
  machine_type = "e2-small"
  zone         = var.zone

  tags = ["worker", "private"]

  labels = {
    role    = "caller-worker"
    project = "iii-devops"
  }

  boot_disk {
    initialize_params {
      image = "ubuntu-os-cloud/ubuntu-2204-lts"
      size  = 15
      type  = "pd-balanced"
    }
  }

  network_interface {
    subnetwork = google_compute_subnetwork.private.id
    # No access_config — no external IP
  }

  metadata = {
    ssh-keys = "${var.ssh_user}:${var.ssh_public_key}"
  }

  service_account {
    scopes = ["cloud-platform"]
  }

  # Ensure NAT is ready so this VM can reach the internet for apt/npm
  depends_on = [
    google_compute_router_nat.iii_nat,
  ]
}

# -----------------------------------------------------------------------------
# VM 3: inference-vm
# Role:    Inference worker — runs ML model (private, no external IP)
# Subnet:  Private (10.0.2.0/24)
# Machine: e2-medium (1 vCPU, 4 GB RAM — needed for ML model loading)
# Disk:    30 GB pd-balanced, Ubuntu 22.04 LTS (extra space for model files)
# -----------------------------------------------------------------------------
resource "google_compute_instance" "inference" {
  name         = "inference-vm"
  machine_type = "e2-medium"
  zone         = var.zone

  tags = ["worker", "private"]

  labels = {
    role    = "inference-worker"
    project = "iii-devops"
  }

  boot_disk {
    initialize_params {
      image = "ubuntu-os-cloud/ubuntu-2204-lts"
      size  = 30
      type  = "pd-balanced"
    }
  }

  network_interface {
    subnetwork = google_compute_subnetwork.private.id
    # No access_config — no external IP
  }

  metadata = {
    ssh-keys = "${var.ssh_user}:${var.ssh_public_key}"
  }

  service_account {
    scopes = ["cloud-platform"]
  }

  # Ensure NAT is ready so this VM can reach the internet for apt/pip
  depends_on = [
    google_compute_router_nat.iii_nat,
  ]
}
