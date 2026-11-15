# Arquitectura MLOps en ColabBio: MLflow & Triton Inference Server

Este documento detalla la integración de MLflow y Triton Inference Server en el orquestador Nextflow de ColabBio, estandarizando el ciclo de vida del Machine Learning para todos los Tenants de la plataforma (Data Mesh).

## 1. Visión General

ColabBio expone a los tenants un conjunto de **Nextflow Modules (Plantillas)**. Estas plantillas abstraen la complejidad de Kubernetes y las APIs, permitiendo que la subida de modelos generados y el despliegue de inferencias sea un proceso estandarizado y transparente.

### Componentes de Plataforma:
1. **MLflow (Model Registry & Tracking):** Actúa como fuente central de la verdad para todos los pesos (`.pt`, `.onnx`), métricas de entrenamiento y versionado.
2. **Triton Inference Server:** Servidor de Inferencia optimizado de NVIDIA que carga modelos dinámicamente desde un *Model Repository* central (ej. un PVC sobre MedVFS o un Bucket de S3).
3. **Nextflow Runner (K8s Executor):** Orquestador que lanza los entrenamientos pesados y ejecuta los módulos de sincronización con MLflow y Triton.

---

## 2. Escenarios Soportados y Plantillas Nextflow

### A. Modelos Generados en Plataforma (Train & Deploy)
Cuando el Tenant usa recursos de ColabBio para entrenar:
- `MLFLOW_REGISTER`: Toma los pesos generados por el proceso de entrenamiento del tenant, extrae las métricas, y las publica en el registro interno de MLflow utilizando una imagen `colabbio/mlflow-cli`.
- `TRITON_DEPLOY`: Toma el `model_uri` de MLflow, formatea los binarios si es necesario (ONNX/TorchScript), los sitúa en el `Model Repository` de Triton, y llama a la API de Triton para forzar un *Model Reload* dinámico.

### B. Bring Your Own Model (BYOM)
Cuando el Tenant proporciona un Docker exótico ya preparado (e.g., una inferencia con binarios muy específicos que Triton no soporta):
- `CUSTOM_DOCKER_DEPLOY`: Nextflow orquesta una llamada a la API de Kubernetes para aplicar un `Deployment` e inyectar el contenedor del Tenant en un namespace de inferencia controlado.

---

## 3. Análisis de Caso de Uso: Piloto Tenant `SlideLab + ABMIL`

Actualmente, el pipeline `main.nf` del Tenant ejecuta `SLIDELAB_EXTRACT` y `ABMIL_TRAIN`. El pipeline finaliza con un archivo `model.pt` huérfano dentro del clúster de Kubernetes, sin versionado ni capacidad de inferencia web.

Con la integración de los nuevos módulos de ColabBio, el `main.nf` del Tenant se modificaría de la siguiente forma:

### El Pipeline Antes
```groovy
process SLIDELAB_EXTRACT { ... }
process ABMIL_TRAIN { ... }

workflow {
    SLIDELAB_EXTRACT(vfs_dir)
    ABMIL_TRAIN(SLIDELAB_EXTRACT.out.features)
}
```

### El Pipeline Ahora (Estándar ColabBio)
El código de extracción de SlideLab y de entrenamiento de ABMIL sigue siendo propiedad del Tenant y queda intacto (desacoplamiento total). Sin embargo, el Tenant importa nuestros módulos MLOps para completar el ciclo de vida:

```groovy
// 1. El Tenant importa los módulos de la Plataforma ColabBio
include { MLFLOW_REGISTER; TRITON_DEPLOY } from '../cb-nextflow-modules/mlops.nf'

process SLIDELAB_EXTRACT { ... }

process ABMIL_TRAIN {
    // 2. El Tenant expone explicitamente los pesos y métricas como canales (channels)
    output:
    path "output/model.pt", emit: weights
    path "output/metrics.json", emit: metrics
}

workflow {
    // 3. Flujo normal de Feature Extraction y Entrenamiento
    SLIDELAB_EXTRACT(vfs_dir)
    ABMIL_TRAIN(SLIDELAB_EXTRACT.out.features)
    
    // 4. Integración Automágica con Plataforma
    MLFLOW_REGISTER(
        model_name: "abmil_wsi_classifier",
        weights: ABMIL_TRAIN.out.weights,
        metrics: ABMIL_TRAIN.out.metrics
    )
    
    // 5. Despliegue en Triton
    TRITON_DEPLOY(
        model_uri: MLFLOW_REGISTER.out.model_uri,
        triton_repo_path: "${vfs_dir}/triton_models"
    )
}
```

### Impacto del Cambio en el Piloto
1. **Gobernanza:** Cada vez que el tenant ejecute el Job de K8s, MLflow guardará automáticamente un registro inmutable con la versión de ABMIL, las métricas de *accuracy* y el binario `model.pt`.
2. **Despliegue Inmediato:** Al finalizar el entrenamiento, el modelo estará vivo instantáneamente y respondiendo a peticiones HTTP/gRPC a través de la IP del Triton Inference Server.
3. **Cero Ops para el Tenant:** El Tenant (Data Scientist) no necesita saber nada de Kubernetes, Helm, ni de la API REST de Triton. Su única interfaz es el script de Nextflow (DSL2).

---

## Documentación Relacionada
- [Guía Operativa DevOps: Despliegue de MLflow Híbrido (Local K8s + Tailscale + GCS)](file:///home/jmolmo/git/colabbio/cb-devops/docs/hybrid-mlflow-tailscale-gcs-ops.md) (`CB-OPS-MLFLOW-001`)
- [Arquitectura MLOps Híbrida: Central MLflow sobre Tailscale & GCS Artifact Store](file:///home/jmolmo/git/colabbio/cb-docs/architecture/hybrid-mlflow-tailscale-gcs-architecture.md) (`CB-ARCH-MLOPS-003`)
