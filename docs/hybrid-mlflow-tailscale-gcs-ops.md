# 🛠️ Guía Operativa DevOps: Despliegue de MLflow Híbrido (Local K8s + Tailscale + GCS)

**Código Documento:** `CB-OPS-MLFLOW-001`  
**Estado:** Producción  
**Fecha:** 2026-08-25  
**Audiencia:** Ingenieros DevOps y MLOps de ColabBio  

---

## 1. Configuración de Helm en Kubernetes Local (`cb-devops`)

Para configurar el chart de MLflow en K8s local/MicroK8s utilizando PostgreSQL local y GCS como *Artifact Store*:

### `mlflow-values.yaml` (Producción / Dev Híbrido):
```yaml
# ==============================================================================
# ColabBio MLflow Helm Configuration — Hybrid Mode (Local DB + GCS Artifacts)
# ==============================================================================
replicaCount: 1

image:
  repository: ghcr.io/mlflow/mlflow
  tag: v2.14.1
  pullPolicy: IfNotPresent

backendStore:
  postgresql:
    enabled: true
    host: "postgres-postgresql.colabbio-dev.svc.cluster.local"
    port: 5432
    database: "mlflow_db"
    user: "mlflow_user"
    existingSecret: "colabbio-secrets"
    secretKeys:
      passwordKey: "postgres-mlflow-password"

artifactRoot:
  gcs:
    enabled: true
    bucket: "colabbio-mlflow-artifacts"
    prefix: "registry"
  local:
    enabled: false

extraEnv:
  - name: GOOGLE_APPLICATION_CREDENTIALS
    value: "/etc/gcp/service-account.json"

extraVolumeMounts:
  - name: gcp-sa-volume
    mountPath: "/etc/gcp"
    readOnly: true

extraVolumes:
  - name: gcp-sa-volume
    secret:
      secretName: "gcp-mlflow-sa-secret"

service:
  type: ClusterIP
  port: 5000

ingress:
  enabled: true
  className: "nginx"
  hosts:
    - host: "mlflow.colabbio.lan"
      paths:
        - path: /
          pathType: Prefix
```

---

## 2. Exposición y Conectividad sobre la Red Mallada Tailscale

Para que las VMs de GPU en Google Cloud y los nodos Edge de los hospitales puedan comunicarse con el MLflow local:

1. **Servicio Tailscale K8s Operator o Sidecar:**
   El pod o Ingress de MLflow expone su puerto 5000 a la red Tailscale con la etiqueta `tag:mlops`.
   ```bash
   # MagicDNS de Tailscale asignado:
   http://cb-mlflow.colabbio-mesh.ts.net:5000
   ```

2. **Verificación de Conectividad desde GCP:**
   Desde la VM de GCP GPU:
   ```bash
   # Test de ping y HTTP hacia el servidor local
   tailscale ping cb-mlflow.colabbio-mesh.ts.net
   curl -I http://cb-mlflow.colabbio-mesh.ts.net:5000/health
   ```

---

## 3. Comandos de Inicialización y Testing

### Lanzar un Run de Prueba desde GCP con Python:
```python
import mlflow
import os

# Configuración del Tracking Server local sobre Tailscale
mlflow.set_tracking_uri("http://cb-mlflow.colabbio-mesh.ts.net:5000")
mlflow.set_experiment("tcga_scale_benchmark")

with mlflow.start_run(run_name="abmil_resnet50_fold1"):
    # Log de parámetros y métricas (viaja ligero a local K8s)
    mlflow.log_param("backbone", "resnet50")
    mlflow.log_param("epochs", 100)
    mlflow.log_metric("val_roc_auc", 0.942)
    mlflow.log_metric("pac_bound", 0.965)
    
    # Log de artefacto pesado (sube directo a gs://colabbio-mlflow-artifacts/)
    with open("model_weights.pt", "w") as f:
        f.write("DUMMY_WEIGHTS_OR_TORCH_BIN")
    mlflow.log_artifact("model_weights.pt", artifact_path="weights")

print("✅ Run completado y registrado exitosamente en el MLflow central.")
```

---

## 4. Troubleshooting Rápido

| Síntoma | Causa Probable | Solución |
|---|---|---|
| `Connection refused: 5000` desde GCP | Tailscale no está activo en la VM de GCP o en K8s | Ejecutar `tailscale status` en ambos extremos y verificar que pertenecen a la misma tailnet. |
| `AccessDeniedException: 403` al subir modelo | Falta de permisos en el bucket de GCS | Verificar que el Service Account de GCP tenga el rol `roles/storage.objectAdmin` sobre `gs://colabbio-mlflow-artifacts`. |
| Lentitud extrema al subir modelos | El script intenta subir el modelo a través de la API REST local en vez de GCS | Asegurarse de tener instalado `google-cloud-storage` en el entorno Python de GCP. |
