# Guía de Operaciones CLI — ColabBio DevOps & SysAdmin

Esta guía documenta la utilización de la herramienta de línea de comandos unificada **`colabbio`** (`cb-svc-cli`) para ingenieros de sistemas, DevOps, Data Stewards y administradores de infraestructura hospitalaria.

---

## 1. Localización y Ejecución

El punto de entrada unificado es el script:
```bash
/home/jmolmo/git/colabbio/cb-devops/scripts/colabbio
```

### Configuración de Variables de Entorno (Opcional)
```bash
# URL del backend AI / Companion (por defecto: http://localhost:8080)
export COLABBIO_AI_URL="http://cb-svc-ai.colabbio:8080"

# Namespace Kubernetes objetivo (por defecto: colabbio)
export COLABBIO_NAMESPACE="colabbio-prod"
```

---

## 2. Gestión de Usuarios y Roles Clínicos (`colabbio user`)

Permite aprovisionar y gestionar patólogos, investigadores y administradores en la plataforma:

```bash
# Listar usuarios clínicos registrados (opcionalmente filtrados por tenant)
colabbio user list --tenant hospital-la-fe

# Ver detalle, roles y permisos de un usuario específico
colabbio user get --username dr.garcia

# Crear un nuevo usuario clínico
colabbio user create --username dr.novo --email novo@hospital.es --password "Secret2026!" --role PATHOLOGIST --tenant hospital-la-fe

# Asignar un rol clínico adicional a un usuario existente
colabbio user assign-role --username dr.novo --role ROLE_STUDY_MANAGER

# Eliminar un usuario clínico
colabbio user delete --username dr.novo

# Consultar el catálogo oficial de roles RBAC del sistema
colabbio user roles
```

---

## 3. Gestión de Modelos, Carga Dinámica y Comparativa (`colabbio model`)

Gestión integral del ciclo de vida de modelos en NVIDIA Triton y visor clínico:

```bash
# Listar modelos disponibles en el clúster
colabbio model list

# Inspeccionar ficha técnica, tensores de entrada/salida y firma SHA-256
colabbio model inspect --name abmil-brca-v1

# Cargar en caliente un nuevo modelo en la GPU de Triton y en el catálogo del visor
colabbio model load --name ki67_cell_density --version 1 --format ONNX --path /data/models/ki67.onnx --tenant hospital-la-fe

# Comparar 2 versiones de un modelo (Champion v1 vs Challenger v2) sobre una WSI
colabbio model compare --name abmil-brca-v1 --v1 1 --v2 2 --wsi WSI-BRCA-001

# Promocionar una versión validada como Champion en producción y visor
colabbio model promote --name abmil-brca-v1 --version 2 --study slidelab-abmil-study.yaml
```

---

## 4. Catálogo de Modelos en MLflow (`colabbio mlflow`)

Permite conectar el Model Registry de MLflow con Triton y los visores clínicos por tenant:

```bash
# Listar modelos en MLflow (modelos globales + modelos del tenant especificado)
colabbio mlflow list --tenant hospital-la-fe

# Listar todos los modelos del ecosistema (Globales y de todos los Tenants)
colabbio mlflow list --tenant all

# Descargar artefacto de MLflow y desplegarlo en caliente a Triton y visor
colabbio mlflow deploy --model abmil-brca-hospital-la-fe --version 2.1.0 --tenant hospital-la-fe
```

---

## 5. Comandos Operacionales de Infraestructura y Nodos

### 5.1. Nodos y Hardware (`colabbio node`)
```bash
# Diagnóstico de CPU, RAM, SO y red Tailscale
colabbio node status

# Diagnóstico de aceleradores GPU NVIDIA
colabbio node status --gpu

# Lectura de los logs de bootstrap de la máquina
colabbio node logs --lines 100
```
* **Fichero de log:** `/var/log/colabbio/node-init.log`
* **Fichero de manifest:** `/etc/colabbio/node-manifest.json`

### 5.2. Estado del Clúster K8s (`colabbio cluster`)
```bash
# Auditoría de pods, servicios e Ingress
colabbio cluster audit

# Streaming de logs de microservicios (omero, triton, fhir, ai)
colabbio cluster logs --service triton --lines 50
```

### 5.3. Benchmarking de Servidores de Inferencia (`colabbio inference`)
```bash
# Benchmark de latencia de paso adelante y mapas de atención en NVIDIA Triton
colabbio inference benchmark --model abmil-brca-v1 --concurrency 4
```

### 5.4. Calidad de Datos OMOP CDM (`colabbio tenant`)
```bash
# Auditoría OHDSI Data Quality Dashboard para un hospital/tenant
colabbio tenant audit --tenant hospital-la-fe
```

### 5.5. Servidor de Visor OMERO (`colabbio visor`)
```bash
# Estado de OMERO.server y bridge DeepZoom
colabbio visor status

# Ingesta por lotes de imágenes gigapíxel (SVS, NDPI, MRXS)
colabbio visor ingest --path /data/wsi_samples/
```

---

## 6. Consultas en Lenguaje Natural con el Clinical Companion

```bash
# Consulta puntual rápida
colabbio ask "cuales son los modelos en triton"

# Diagnóstico de biopsia WSI
colabbio ask "analiza la biopsia de la slide 1092"

# Sesión conversacional continua (REPL)
colabbio chat
```
* **Comandos dentro del chat:** `exit`, `quit`, `clear`, `help`.
* **Degradación ANSI:** Los widgets visuales (`score_bar`, `omero_viewport_action`, `system_telemetry_badge`) se formatean automáticamente con barras de caracteres Unicode y badges legibles en terminal.
