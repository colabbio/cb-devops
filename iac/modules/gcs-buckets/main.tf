# GCS Buckets module — ColabBio Genomics Storage
# Crea buckets GCS para el Genomics adapter (v3)
# Equivalente a los buckets de artefactos de ce-devops

variable "project_id" { type = string }
variable "region"     { type = string }
variable "environment" { type = string }

resource "google_storage_bucket" "genomics_raw" {
  name          = "colabbio-genomics-raw-${var.environment}"
  project       = var.project_id
  location      = var.region
  force_destroy = var.environment != "prod"

  uniform_bucket_level_access = true

  labels = {
    environment = var.environment
    managed_by  = "terraform"
    component   = "genomics"
  }

  lifecycle_rule {
    action { type = "Delete" }
    condition { age = var.environment == "prod" ? 365 : 30 }
  }
}

resource "google_storage_bucket" "genomics_processed" {
  name          = "colabbio-genomics-processed-${var.environment}"
  project       = var.project_id
  location      = var.region
  force_destroy = var.environment != "prod"

  uniform_bucket_level_access = true

  labels = {
    environment = var.environment
    managed_by  = "terraform"
    component   = "genomics"
  }
}

# Bucket para datasets materializados por MedVFS (backup/cache cloud)
resource "google_storage_bucket" "medvfs_datasets" {
  name          = "colabbio-medvfs-datasets-${var.environment}"
  project       = var.project_id
  location      = var.region
  force_destroy = var.environment != "prod"

  uniform_bucket_level_access = true

  labels = {
    environment = var.environment
    managed_by  = "terraform"
    component   = "medvfs"
  }
}

output "genomics_raw_bucket" {
  value = google_storage_bucket.genomics_raw.name
}

output "genomics_processed_bucket" {
  value = google_storage_bucket.genomics_processed.name
}

output "medvfs_datasets_bucket" {
  value = google_storage_bucket.medvfs_datasets.name
}
