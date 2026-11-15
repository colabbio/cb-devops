# 🚀 Guía de Despliegue DevOps: Nextflow GPU Spot Worker para Entrenamiento a Escala

**Código Documento:** `CB-OPS-NEXTFLOW-002`  
**Estado:** Producción  
**Fecha:** 2026-08-25  
**Audiencia:** Ingenieros DevOps y MLOps  

---

## 1. Visión General de Operaciones

Esta guía describe el procedimiento operativo estándar para aprovisionar un **GPU Spot Worker efímero en Google Cloud Platform (GCP)** y ejecutar el entrenamiento a escala de **TCGA-BRCA (735 pacientes, 100 epochs, 5-Fold Cross Validation)** utilizando **Nextflow**, **MedVFS** y **Docker**.

---

## 2. Requisitos Previos y Variables de Entorno

### Parámetros de la Instancia en GCP:
* **Tipo de Máquina:** `g2-standard-8` (8 vCPUs, 32 GB RAM, 1x NVIDIA L4 24GB GPU) o `n1-standard-8` (1x NVIDIA T4 16GB GPU).
* **Modo de Aprovisionamiento:** **Spot / Preemptible** (~$0.25/hora).
* **Disco de Arranque:** 100 GB SSD (Ubuntu 22.04 LTS con controladores NVIDIA preinstalados).

---

## 3. Script Automatizado Todo-en-Uno: `launch-gcp-training-job.sh`

Para automatizar la validación de manifiestos, el aprovisionamiento de la VM Spot en GCP y la ejecución de Nextflow, se incluye el script oficial:

```bash
# Ejecución estándar con parámetros por defecto (GCP Spot NVIDIA L4 + TCGA 735 casos)
bash cb-devops/scripts/launch-gcp-training-job.sh

# Modo Dry-Run (Validar manifiestos y previsualizar startup script sin coste cloud)
bash cb-devops/scripts/launch-gcp-training-job.sh --dry-run
```

---

## 4. Procedimiento Manual Paso a Paso (Referencia de Bajo Nivel)

### Paso 1: Configurar Red Privada Tailscale y Acceso a GCP
En la VM de GCP recién creada:
```bash
# 1. Unir la VM de GCP a la red privada Tailscale
sudo tailscale up --authkey="tskey-auth-XXXXXXXXXXXX" --hostname="gcp-gpu-worker-01"

# 2. Verificar conectividad hacia el plano de control local
curl -I http://cb-mlflow.colabbio-mesh.ts.net:5000/health
```

### Paso 2: Levantar el Servicio de Datos Virtuales MedVFS
Montamos las 735 biopsias gigapíxel de TCGA directamente desde GCS (`gs://idc-open-data`) sin descarga previa:

```bash
# Crear directorio de montaje POSIX
sudo mkdir -p /data/medvfs /var/cache/medvfs
sudo chmod -R 777 /data/medvfs /var/cache/medvfs

# Arrancar contenedor MedVFS en segundo plano
docker run -d \
  --name medvfs-server \
  --privileged \
  --restart unless-stopped \
  -v /data/medvfs:/data/vfs \
  -v /var/cache/medvfs:/var/cache/medvfs \
  -v /etc/colabbio/tcga-brca-gcs-scale-vfs.yaml:/config/vfs.yaml \
  colabbio/medvfs:latest \
  serve --config /config/vfs.yaml
```

### Paso 3: Ejecutar el Pipeline de Entrenamiento con Nextflow

Ejecutamos el pipeline oficial [`cb-slidelab-abmil/pipelines/main.nf`](file:///home/jmolmo/git/colabbio/cb-slidelab-abmil/pipelines/main.nf) utilizando el perfil `gpu`:

```bash
# Exportar variables de tracking y credenciales GCS
export MLFLOW_TRACKING_URI="http://cb-mlflow.colabbio-mesh.ts.net:5000"
export GOOGLE_APPLICATION_CREDENTIALS="/etc/colabbio/gcp-sa-key.json"

# Lanzar Nextflow con soporte GPU
nextflow run cb-slidelab-abmil/pipelines/main.nf \
  -profile gpu \
  --vfs_mount "/data/medvfs" \
  --device "cuda" \
  -resume
```

---

## 4. Verificación y Monitoreo del Entrenamiento

1. **Monitoreo de GPU:**
   ```bash
   watch -n 1 nvidia-smi
   ```
2. **Auditoría de Métricas en MLflow Local:**
   * Abrir el navegador en `http://mlflow.colabbio.lan` o `http://cb-mlflow.colabbio-mesh.ts.net:5000`.
   * Verificar la evolución en tiempo real de `train_loss`, `val_loss`, `roc_auc` y `pac_certainty_bound`.
3. **Verificación de Pesos en GCS:**
   ```bash
   gcloud storage ls gs://colabbio-mlflow-artifacts/experiments/tcga-scale/
   ```

---

## 5. Destrucción de la Instancia (Teardown)

Una vez completado el pipeline y registrados los artefactos en MLflow y GCS:
```bash
# Destruir la VM de GCP para detener la facturación (0€ coste residual)
gcloud compute instances delete gcp-gpu-worker-01 --zone=europe-west1-b --quiet
```
