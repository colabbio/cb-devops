# ─── Terraform module: ColabBio OMERO ────────────────────────────────────────
#
# Gestiona el despliegue de OMERO.server + OMERO.web mediante el Helm chart
# local del repositorio cb-devops.
#
# Diseñado para ser invocado desde el módulo raíz de cb-devops/terraform/:
#
#   module "omero" {
#     source      = "./modules/omero"
#     namespace   = "colabbio"
#     environment = "dev"
#     chart_path  = "../../cluster/charts/omero"
#   }
#
# El módulo gestiona EXCLUSIVAMENTE recursos K8s (namespace + Helm release).
# Los recursos de almacenamiento cloud (GCS, S3) se gestionan desde el módulo
# "storage" del mismo repositorio.
# ─────────────────────────────────────────────────────────────────────────────

terraform {
  required_version = ">= 1.6"
  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = ">= 2.12"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = ">= 2.27"
    }
  }
}

# ─── Variables ───────────────────────────────────────────────────────────────

variable "namespace" {
  description = "Kubernetes namespace where OMERO is deployed"
  type        = string
  default     = "colabbio"
}

variable "environment" {
  description = "Deployment environment: dev | stage | prod"
  type        = string
  default     = "dev"
}

variable "chart_path" {
  description = "Absolute or relative path to the local omero Helm chart"
  type        = string
  default     = "../../../cluster/charts/omero"
}

variable "chart_version" {
  description = "Chart version (sem-ver string)"
  type        = string
  default     = "0.1.0"
}

variable "omero_root_password" {
  description = "OMERO root password — use a secret manager reference in prod"
  type        = string
  sensitive   = true
  default     = "omero"
}

variable "postgres_password" {
  description = "PostgreSQL password for OMERO database — use a secret manager reference in prod"
  type        = string
  sensitive   = true
  default     = "omero"
}

variable "managed_repo_size" {
  description = "PVC size for OMERO ManagedRepository (WSI files)"
  type        = string
  default     = "200Gi"
}

variable "storage_class" {
  description = "StorageClass for OMERO persistent volumes"
  type        = string
  default     = "local-fast-storage"  # MicroK8s hostpath-storage en dev
}

# ─── Namespace ───────────────────────────────────────────────────────────────

resource "kubernetes_namespace" "colabbio" {
  metadata {
    name = var.namespace
    labels = {
      "app.kubernetes.io/managed-by" = "terraform"
      "colabbio/environment"         = var.environment
    }
  }

  lifecycle {
    ignore_changes = [metadata[0].annotations]
  }
}

# ─── Helm release ────────────────────────────────────────────────────────────

resource "helm_release" "omero" {
  name             = "omero"
  namespace        = kubernetes_namespace.colabbio.metadata[0].name
  chart            = var.chart_path
  version          = var.chart_version
  create_namespace = false
  timeout          = 600  # OMERO init puede tardar varios minutos
  wait             = true

  # Override de valores según entorno
  set {
    name  = "server.rootPassword"
    value = var.omero_root_password
  }

  set {
    name  = "postgresql.auth.password"
    value = var.postgres_password
  }

  set {
    name  = "server.persistence.storageClass"
    value = var.storage_class
  }

  set {
    name  = "server.persistence.size"
    value = var.managed_repo_size
  }

  set {
    name  = "postgresql.primary.persistence.storageClass"
    value = var.storage_class
  }

  # En stage/prod activar Ingress
  dynamic "set" {
    for_each = var.environment != "dev" ? [1] : []
    content {
      name  = "web.ingress.enabled"
      value = "true"
    }
  }

  # Fuerza re-deploy cuando cambian secrets (evita drift silencioso)
  set {
    name  = "server.deploymentTimestamp"
    value = timestamp()
  }

  lifecycle {
    ignore_changes = [
      set["server.deploymentTimestamp"],  # timestamp genera diff en cada plan
    ]
  }
}

# ─── Outputs ─────────────────────────────────────────────────────────────────

output "omero_web_service" {
  description = "ClusterIP service name for OMERO.web (use in vfs.yaml as endpoint)"
  value       = "http://omero-web-svc.${var.namespace}.svc.cluster.local:4080"
}

output "omero_ice_service" {
  description = "ClusterIP service name for OMERO.server Ice protocol"
  value       = "omero-server-svc.${var.namespace}.svc.cluster.local:4063"
}

output "helm_status" {
  description = "Helm release status"
  value       = helm_release.omero.status
}
