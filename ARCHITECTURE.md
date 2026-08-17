# ColabBio — DevOps Architecture

## Stack de servicios clínicos open source

### Equivalencia con ColabEdu

| ColabEdu | ColabBio | Rol |
|---|---|---|
| Canvas LMS | **HAPI FHIR** | Servidor de datos clínicos principal |
| Moodle | **OHDSI Atlas + WebAPI** | UI y API REST sobre OMOP CDM |
| PostgreSQL (app) | **OMOP PostgreSQL** | Base de datos CDM estándar |
| Redis | **Nextflow** | Orquestación de pipelines ML |
| Firebase | *(no aplica)* | Auth: SMART-on-FHIR / Keycloak |

---

## Servicios open source por capa

### 1. FHIR Layer — `hapiproject/hapi`

| Componente | Imagen | Puerto | Descripción |
|---|---|---|---|
| **HAPI FHIR Server** | `hapiproject/hapi:latest` | 8080 | FHIR R4 completo. UI web incluida. |
| **HAPI Postgres** | `postgres:16` | 5432 | Backend persistente para HAPI |

- Helm chart: `oci://registry-1.docker.io/bitnamicharts/hapi-fhir-jpaserver` (community)
- Alternativa: chart custom en `cb-devops/cluster/charts/hapi-fhir/`

### 2. OMOP CDM Layer — OHDSI Stack

| Componente | Imagen | Puerto | Descripción |
|---|---|---|---|
| **OMOP PostgreSQL** | `postgres:16-alpine` | 5433 | CDM v5.4 schema + datos |
| **OHDSI WebAPI** | `ohdsi/webapi:latest` | 8081 | REST API sobre OMOP (cohorts, analysis) |
| **OHDSI Atlas** | `ohdsi/atlas:latest` | 8082 | UI web para exploración de cohorts |
| **ACHILLES** | `ohdsi/achilles:latest` | — | Data quality & characterization (batch job) |
| **DataQualityDashboard** | `ohdsi/dqd:latest` | — | 3,000+ DQ checks (batch job) |

- Broadsea (oficial): https://github.com/OHDSI/Broadsea — Docker Compose
- Helm: charts custom en `cb-devops/cluster/charts/ohdsi-webapi/` y `ohdsi-atlas/`

### 3. Data Loading — ETL Tools

| Herramienta | Uso | Cuándo |
|---|---|---|
| **Synthea** | Genera pacientes sintéticos → FHIR/OMOP | Dev & testing |
| **ETL-Synthea** | Carga output Synthea → OMOP CDM | Dev & testing |
| **WhiteRabbit** | Escanea fuentes reales y mapea a OMOP | Producción: análisis de fuentes |
| **USAGI** | Mapeo de vocabularios locales → OMOP | Producción: normalización |
| **Vocab loader** | Carga vocabularios OMOP (SNOMED, LOINC…) | Inicial + actualizaciones |

### 4. Genomics Layer (v3) — Planificado

| Componente | Backend | Descripción |
|---|---|---|
| **Hail** | GCS/S3 | Framework ML genómico (PySpark) |
| **CanDIG** | NFS/S3 | API de acceso a datos genómicos privados |
| **HTSlib/Samtools** | Local/NFS | Acceso VCF/CRAM/BAM |

### 5. DICOM/WSI Layer (v4)

| Componente | Imagen | Descripción |
|---|---|---|
| **Orthanc** | `jodogne/orthanc` | PACS DICOM open source + DICOMweb |
| **OpenSlide** | library | Lectura de imágenes WSI (SVS, NDPI, MRXS) |
| **PixelMed** | `pixelmed/pixelmedserver` | Servidor DICOM-SR + SR viewer |

### 6. Model Context Protocol (MCP) Layer — `charts/mcp-stack`

Proporciona herramientas estandarizadas de contexto e interoperabilidad clínica para el **AI Companion** y flujos **LangGraph4j**:

| Servidor MCP | Imagen | Puerto | Transporte | Descripción |
|---|---|---|---|---|
| **`mcp-omop`** | `ghcr.io/colabbio/mcp-omop` | 8080 | HTTP + SSE | Consultas de cohortes OMOP CDM y vocabularios ATHENA |
| **`mcp-dicom`** | `ghcr.io/colabbio/mcp-dicom` | 8081 | HTTP + SSE | Búsqueda y metadatos DICOMweb (QIDO-RS / WADO-RS) |
| **`mcp-fhir`** | In-process en `cb-svc-ai` | 8080 | In-Memory / SSE | Operaciones HAPI FHIR CRUD y consultas especializadas |

### MLOps & AI Inference (Data Science)
This layer orchestrates AI model training, versioning, and real-time inference execution.

- **Storage & Registry**: `colabbio-mlflow` running natively with `PostgreSQL` and an artifact store (`MinIO` or GCS/PVC) depending on the environment mode.
- **Inference Engine**: `NVIDIA Triton Inference Server`. Loaded dynamically based on the mode (e.g. GPU resources only in `prod` mode). Exposes high-performance gRPC for WSI model serving.
- **Inference Orchestration (Server-Driven UI)**: The backend (`cb-svc-ai`) relies on the **A2UI Ecosystem** inherited from ColabEdu. It uses Redis Jobs for asynchronous model execution and WebSockets/CloudEvents to push dynamically generated UI Widgets (Server-Driven UI) back to the pathologist's Companion interface in Flutter.

#### Real-Time Context Synchronization (Roadmap)
The `A2UIMedicalViewerWidget` (which embeds the OMERO web viewer in the Flutter frontend) is designed to operate asynchronously. While the current implementation requires the user to explicitly invoke an AI tool via the Companion (which triggers the extraction of the current viewport coordinates), the architecture supports future **Real-Time Context Synchronization**. In this future state, the viewer will stream viewport updates (panning/zooming) over WebSockets back to `cb-svc-ai`, maintaining a live twin state in the backend. This allows the backend to proactively suggest AI tools or pre-warm Triton model caches based on the pathologist's navigation patterns.

---

## DevOps: Arquitectura Componible

### Nivel 1 — Local (Docker Compose)

```
cb-devops/local/
├── docker-compose.yml      # HAPI FHIR + OMOP + Atlas + WebAPI
├── docker-compose.min.yml  # Solo OMOP Postgres (dev ligero)
└── init-sql/               # Schema OMOP CDM + seed data
```

### Nivel 2 — Helm + Skaffold (Kubernetes)

El despliegue en clúster usa un modelo **componible**. Los perfiles de `skaffold.yaml` no tienen valores "hardcoded", sino que apilan ficheros de configuración (`valuesFiles`) provenientes de dos dimensiones:

1. **Entornos Lógicos (`environments/`)**: Dimensionamiento, nombres de DBs.
   - `dev/`, `stage/`, `prod/`
2. **Modos de Infraestructura (`modes/`)**: StorageClasses, Ingress, dependencias externas.
   - `local/` (Minikube, K3s)
   - `existing/` (Clúster Base On-Premise)
   - `cloud/` (Infraestructura como Código, bases gestionadas)

```
cb-devops/cluster/
├── skaffold.yaml           # Despliegue componible
├── environments/           # (1) Configuración de Negocio
├── modes/                  # (2) Configuración de Infraestructura
├── cb-secrets/             # Secrets (no commitear)
└── charts/                 # Helm charts propios
```

**Ejemplo de Despliegue para un Partner (On-Premise):**
El partner carga primero el entorno, luego el modo infraestructura, y finalmente un override local:
`environments/dev/values.yaml` + `modes/existing/values.yaml` + `partner-override.yaml`

### Nivel 3 — Cloud IaC (Terraform)

Esta capa se integra directamente con el modo `cloud/` de Kubernetes.
```
cb-devops/iac/
├── providers.tf            # GCP / (futuro: AWS)
├── terraform.tfvars
├── modules/
│   ├── gke-cluster/        # GKE si se escala a cloud
│   ├── gcs-buckets/        # Buckets GCS para genomics storage
│   └── cloudsql/           # Cloud SQL como backend OMOP en prod
└── environments/
    ├── dev/
    ├── stage/
    └── prod/
```

---

## Arquitectura de red en MicroK8s

```
Internet / VPN
      │
  [ Ingress / Tailscale ]
      │
  ┌───┴────────────────────────────────┐
  │   namespace: colabbio-dev          │
  │                                    │
  │  ┌──────────┐  ┌────────────────┐  │
  │  │ HAPI FHIR│  │ OHDSI WebAPI   │  │
  │  │  :8080   │  │    :8081       │  │
  │  └─────┬────┘  └───────┬────────┘  │
  │        │               │           │
  │  ┌─────▼───────────────▼────────┐  │
  │  │     OMOP PostgreSQL :5432    │  │
  │  └─────────────────────────────┘  │
  │                                    │
  │  ┌──────────────────────────────┐  │
  │  │  MedVFS Init Container       │  │
  │  │  (setup phase → PVC)         │  │
  │  └──────────────┬───────────────┘  │
  │                 │                  │
  │  ┌──────────────▼───────────────┐  │
  │  │  ML Training Job (Nextflow)  │  │
  │  │  /data/patients.csv          │  │
  │  └──────────────────────────────┘  │
  └────────────────────────────────────┘
```

---

## Roadmap de servicios

| Sprint | Servicio | Estado |
|---|---|---|
| S1 | OMOP PostgreSQL (Docker Compose) | ✅ Hecho |
| S1 | HAPI FHIR (Docker Compose) | ✅ Hecho |
| S2 | OHDSI WebAPI + Atlas (Docker Compose) | 🔜 Próximo |
| S2 | Skaffold + Helm dev profile (MicroK8s) | 🔜 Próximo |
| S3 | Synthea ETL loader (init job K8s) | Planificado |
| S3 | Terraform GCS buckets (Genomics) | Planificado |
| S4 | Orthanc DICOM (MicroK8s) | Planificado |
