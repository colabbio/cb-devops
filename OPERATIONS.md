# ColabBio — Guía de Operaciones de Infraestructura

Todos los componentes de ColabBio pueden desplegarse de **dos formas equivalentes**:

| Modo | Herramienta | Cuándo usar |
|---|---|---|
| **Local** | `docker compose` | Desarrollo de adaptadores Go, pruebas unitarias de pipeline |
| **Cluster** | Skaffold + Helm + MicroK8s | Integración, staging, producción soberana |

---

## Mapa completo de componentes

```
┌─────────────────┬──────────────────────────────┬────────────────────────────────────┐
│ Componente      │ Docker Compose (local)        │ Helm Chart (cluster MicroK8s)       │
├─────────────────┼──────────────────────────────┼────────────────────────────────────┤
│ OMOP CDM        │ omop-postgres (5433)          │ bitnami/postgresql                 │
│ HAPI FHIR R4    │ hapi-fhir (8090)              │ charts/hapi-fhir                   │
│ OHDSI WebAPI    │ ohdsi-webapi (8081) [ohdsi]   │ charts/ohdsi-webapi [stage+prod]   │
│ OHDSI Atlas     │ ohdsi-atlas (8082)  [ohdsi]   │ charts/ohdsi-atlas  [stage+prod]   │
│ OMERO.server    │ omero-server (4063) [omero]   │ charts/omero                       │
│ OMERO.web       │ omero-web (4080)    [omero]   │ charts/omero                       │
│ MedVFS (Go)     │ binary local                  │ charts/medvfs                      │
│ Synthea Loader  │ synthea-loader      [load]    │ K8s Job (one-shot)                 │
│ MCP Stack (SSE) │ mcp-stack (8080/8081)         │ charts/mcp-stack                   │
└─────────────────┴──────────────────────────────┴────────────────────────────────────┘
```

> [!TIP]
> Los **profiles** de Docker Compose (`ohdsi`, `omero`, `load`) mapean 1:1 con los
> **profiles de Skaffold** (`dev`, `stage`, `prod`). Misma lógica, distinto runner.

---

## Modo Local — Docker Compose

### Prerrequisitos
```bash
docker --version     # >= 24.0
docker compose version  # >= 2.20 (plugin v2)
```

### Recetas de inicio

```bash
cd cb-devops/local

# Mínimo: solo OMOP + FHIR (para desarrollar adaptadores Go)
docker compose up -d omop-postgres hapi-fhir

# Stack OHDSI completo (Atlas + WebAPI)
docker compose --profile ohdsi up -d

# Stack OMERO (WSI / patología digital)
docker compose --profile omero up -d

# TODO: stack completo
docker compose --profile ohdsi --profile omero up -d

# Carga datos sintéticos Synthea (UNA sola vez)
docker compose --profile load up synthea-loader
```

### URLs locales
| Servicio | URL |
|---|---|
| HAPI FHIR UI | http://localhost:8090 |
| HAPI FHIR API | http://localhost:8090/fhir |
| OHDSI WebAPI | http://localhost:8081/WebAPI |
| OHDSI Atlas | http://localhost:8082 |
| OMERO.web | http://localhost:4080 |
| OMOP PostgreSQL | `localhost:5433` (omop_user/omop_pass/omop_cdm) |
| HAPI PostgreSQL | `localhost:5434` (hapi_user/hapi_pass/hapi_db) |
| OMERO PostgreSQL | `localhost:5435` (omero/omero/omero) |

### Ejecutar MedVFS contra el stack local

```bash
# Compilar
cd cb-vfs && go build -o medvfs ./cmd/medvfs

# Apuntar al stack local
./medvfs setup --config examples/vfs-omop-local.yaml
./medvfs setup --config examples/vfs-fhir-local.yaml
./medvfs setup --config examples/vfs-omero-local.yaml
```

### Parar y limpiar

```bash
# Parar sin borrar datos
docker compose --profile ohdsi --profile omero down

# Borrar datos (¡destruye volúmenes!)
docker compose --profile ohdsi --profile omero down -v
```

---

## Modo Cluster — MicroK8s + Skaffold + Helm

### Prerrequisitos
```bash
microk8s version        # >= 1.29
microk8s enable dns storage ingress helm3
skaffold version        # >= 2.10
helm version            # >= 3.14
```

### Despliegue por entorno

```bash
cd cb-devops/cluster

# DEV: OMOP + FHIR + OMERO + MedVFS
skaffold run --profile dev

# STAGE: + OHDSI Atlas/WebAPI
skaffold run --profile stage

# PROD: stack soberano completo
skaffold run --profile prod

# Modo desarrollo continuo (rebuild en cambios)
skaffold dev --profile dev
```

### URLs en cluster (dev, via port-forward)

```bash
# HAPI FHIR
kubectl port-forward -n colabbio-dev svc/colabbio-hapi-fhir 8090:8080

# OMERO.web
kubectl port-forward -n colabbio-dev svc/omero-web-svc 4080:4080

# OMOP PostgreSQL
kubectl port-forward -n colabbio-dev svc/colabbio-omop-postgres 5433:5432
```

### Despliegue Terraform (alternativa a Skaffold para infra)

```bash
cd cb-devops/iac/environments/dev

# Crea terraform.tfvars con:
# project_id = "colabbio-dev"
# environment = "dev"
# kube_context = "microk8s"

terraform init
terraform plan
terraform apply
```

> [!NOTE]
> El módulo `module "omero"` en `iac/main.tf` gestiona el mismo Helm chart que
> Skaffold. Usa Terraform si prefieres gestión de estado declarativa y drift detection.
> Usa Skaffold si prefieres el ciclo dev rápido con hot-rebuild de la imagen MedVFS.

---

## Gestión de Secretos

### Local (dev)
Las credenciales están en texto claro en `docker-compose.yml` — **solo para desarrollo**.

### Cluster (stage/prod)
```bash
# Crear secret K8s (un único comando por entorno)
kubectl create secret generic colabbio-db-secrets \
  --namespace colabbio-stage \
  --from-literal=OMOP_POSTGRES_PASSWORD=<strong-password> \
  --from-literal=OMERO_POSTGRES_PASSWORD=<strong-password>
```

Los charts referencian `existingSecret: colabbio-db-secrets` automáticamente
en stage/prod según las `setValues` de `skaffold.yaml`.

---

## Decisión: ¿Docker Compose vs Helm?

```
¿Desarrollando un adaptador Go nuevo?
  → Docker Compose (arranque en 30s, sin K8s overhead)

¿Haciendo integración con Nextflow pipelines?
  → Skaffold dev (necesitas los PVCs y el service mesh real)

¿Desplegando en el nodo AI del hospital?
  → Terraform apply (estado persistente, drift detection)
```

---

## Suite de Gestión y Telemetría por CLI (`colabbio`)

Para auditoría, diagnóstico y operación sin interfaz gráfica, utiliza el wrapper ejecutable [`cb-devops/scripts/colabbio`](file:///home/jmolmo/git/colabbio/cb-devops/scripts/colabbio):

```bash
# Diagnóstico de hardware de nodo y aceleradores GPU
cb-devops/scripts/colabbio node status --gpu
cb-devops/scripts/colabbio node logs -n 50

# Auditoría de servicios core del clúster (OMERO, Triton, FHIR, Ingress)
cb-devops/scripts/colabbio cluster audit
cb-devops/scripts/colabbio cluster logs --service triton --lines 100

# Benchmark de latencia de inferencia en Triton Server
cb-devops/scripts/colabbio inference benchmark --model abmil-brca-v1 --concurrency 4

# Consulta e interacción en lenguaje natural con el Clinical AI Companion
cb-devops/scripts/colabbio ask "cuales son los modelos en triton"
cb-devops/scripts/colabbio chat
```

### Rutas de Persistencia de Telemetría
* **Logs de inicialización:** `/var/log/colabbio/node-init.log`
* **Manifiesto de nodo:** `/etc/colabbio/node-manifest.json` (IPs Tailscale, GPU, StorageClass)
* **Trazas de pipelines:** `/data/vfs/runs/{run_id}/pipeline_trace.txt`

