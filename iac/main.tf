# Terraform — ColabBio IaC
# Replicates ce-devops/iac pattern for ColabBio infrastructure
#
# Gestiona:
#   - GCS buckets para Genomics adapter (v3)
#   - OMERO (Helm release sobre MicroK8s / GKE)
#   - (futuro) Cloud SQL OMOP en prod, Vertex AI endpoints
#
# Uso (por entorno):
#   cd cb-devops/iac/environments/dev
#   terraform init && terraform apply

terraform {
  required_version = ">= 1.6"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = ">= 2.12"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 2.27"
    }
  }
  # Mismo patrón que ce-devops: backend en GCS
  # backend "gcs" {
  #   bucket = "colabbio-tfstate"
  #   prefix = "terraform/state"
  # }
}

# ─── Providers ───────────────────────────────────────────────────────────────

provider "google" {
  project = var.project_id
  region  = var.region
}

# MicroK8s local: usa el contexto activo en ~/.kube/config
# En GKE prod, configurar con data "google_client_config" y cluster endpoint
provider "kubernetes" {
  config_path    = var.kube_config_path
  config_context = var.kube_context
}

provider "helm" {
  kubernetes {
    config_path    = var.kube_config_path
    config_context = var.kube_context
  }
}

# ─── Variables globales ───────────────────────────────────────────────────────

variable "project_id" {
  description = "GCP Project ID"
  type        = string
}

variable "region" {
  description = "GCP Region"
  type        = string
  default     = "europe-west1"
}

variable "environment" {
  description = "Deployment environment: dev | stage | prod"
  type        = string
}

variable "kube_config_path" {
  description = "Path to kubeconfig file"
  type        = string
  default     = "~/.kube/config"
}

variable "kube_context" {
  description = "kubectl context name (e.g. microk8s)"
  type        = string
  default     = "microk8s"
}

# ─── Módulo OMERO ────────────────────────────────────────────────────────────

module "omero" {
  source      = "../terraform/modules/omero"
  namespace   = "colabbio-${var.environment}"
  environment = var.environment
  chart_path  = "../../cluster/charts/omero"

  # En stage/prod usar variables de entorno o vault para estos valores
  omero_root_password = var.omero_root_password
  postgres_password   = var.omero_postgres_password
  managed_repo_size   = local.omero_repo_size[var.environment]
  storage_class       = "local-fast-storage"
}

locals {
  omero_repo_size = {
    dev   = "50Gi"
    stage = "200Gi"
    prod  = "500Gi"
  }
}

variable "omero_root_password" {
  description = "OMERO root password"
  type        = string
  sensitive   = true
  default     = "omero"
}

variable "omero_postgres_password" {
  description = "PostgreSQL password for OMERO"
  type        = string
  sensitive   = true
  default     = "omero"
}

# ─── Outputs ─────────────────────────────────────────────────────────────────

output "omero_web_endpoint" {
  description = "OMERO.web ClusterIP endpoint (use in vfs.yaml)"
  value       = module.omero.omero_web_service
}

output "omero_ice_endpoint" {
  description = "OMERO.server Ice endpoint"
  value       = module.omero.omero_ice_service
}

# ─── Módulo Orthanc (DICOM RWE Server) ───────────────────────────────────────

module "orthanc" {
  source      = "./modules/orthanc"
  namespace   = "colabbio-${var.environment}"
  environment = var.environment
  chart_path  = "../../cluster/charts/orthanc"

  orthanc_admin_password = var.orthanc_admin_password
  postgresql_password    = var.orthanc_postgres_password
  storage_class          = "local-fast-storage"
}

variable "orthanc_admin_password" {
  description = "Orthanc admin password"
  type        = string
  sensitive   = true
  default     = "orthanc"
}

variable "orthanc_postgres_password" {
  description = "PostgreSQL password for Orthanc index database"
  type        = string
  sensitive   = true
  default     = "orthanc"
}

output "orthanc_dicomweb_url" {
  description = "Orthanc DICOMweb base URL for MedVFS vfs.yaml endpoint config"
  value       = module.orthanc.orthanc_dicomweb_url
}
