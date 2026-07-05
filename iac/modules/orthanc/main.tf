################################################################################
# ColabBio — Terraform module: Orthanc DICOM RWE server
#
# Deploys the colabbio-orthanc Helm release via the Kubernetes/Helm providers.
# Reuses the sizing variables defined in iac/main.tf (var.environment).
#
# Storage sizing:
#   dev   →  20 Gi DICOM PVC
#   stage → 100 Gi DICOM PVC
#   prod  → 500 Gi DICOM PVC
################################################################################

terraform {
  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.0"
    }
  }
}

# ─── Variables ──────────────────────────────────────────────────────────────

variable "namespace" {
  description = "Kubernetes namespace for Orthanc"
  type        = string
}

variable "environment" {
  description = "Deployment environment: dev | stage | prod"
  type        = string
  default     = "dev"
}

variable "chart_path" {
  description = "Relative path to the Orthanc Helm chart"
  type        = string
  default     = "../../cb-devops/cluster/charts/orthanc"
}

variable "storage_class" {
  description = "StorageClass for PVCs"
  type        = string
  default     = "local-fast-storage"
}

variable "orthanc_admin_password" {
  description = "Orthanc admin password"
  type        = string
  sensitive   = true
  default     = "orthanc"  # override in prod via TF_VAR_orthanc_admin_password
}

variable "postgresql_password" {
  description = "PostgreSQL password for Orthanc index database"
  type        = string
  sensitive   = true
  default     = "orthanc"
}

# ─── Sizing map ─────────────────────────────────────────────────────────────

locals {
  sizing = {
    dev = {
      pvc_size        = "20Gi"
      pg_pvc_size     = "5Gi"
    }
    stage = {
      pvc_size        = "100Gi"
      pg_pvc_size     = "20Gi"
    }
    prod = {
      pvc_size        = "500Gi"
      pg_pvc_size     = "50Gi"
    }
  }
  s = local.sizing[var.environment]
}

# ─── Helm release ────────────────────────────────────────────────────────────

resource "helm_release" "orthanc" {
  name      = "colabbio-orthanc"
  namespace = var.namespace
  chart     = var.chart_path
  wait      = true
  timeout   = 300

  set {
    name  = "env"
    value = var.environment
  }

  set_sensitive {
    name  = "auth.adminPassword"
    value = var.orthanc_admin_password
  }

  set_sensitive {
    name  = "postgresql.auth.password"
    value = var.postgresql_password
  }

  set {
    name  = "persistence.storageClass"
    value = var.storage_class
  }

  set {
    name  = "persistence.size.${var.environment}"
    value = local.s.pvc_size
  }

  set {
    name  = "postgresql.primary.persistence.size"
    value = local.s.pg_pvc_size
  }

  # Ingress: disabled in dev, enabled with internal hostname in stage/prod
  set {
    name  = "ingress.enabled"
    value = var.environment != "dev" ? "true" : "false"
  }

  dynamic "set" {
    for_each = var.environment != "dev" ? [1] : []
    content {
      name  = "ingress.host"
      value = var.environment == "prod" ? "dicom.colabbio.hospital.net" : "orthanc.colabbio.internal"
    }
  }
}

# ─── Outputs ────────────────────────────────────────────────────────────────

output "orthanc_service_name" {
  description = "Kubernetes service name for Orthanc"
  value       = "colabbio-orthanc"
}

output "orthanc_dicomweb_url" {
  description = "Internal DICOMweb base URL for MedVFS adapter configuration"
  value       = "http://colabbio-orthanc.${var.namespace}.svc.cluster.local:8042/dicom-web"
}
