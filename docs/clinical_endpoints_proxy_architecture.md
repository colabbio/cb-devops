# Arquitectura de Exposición de Endpoints Clínicos (FHIR, OMOP, DICOM, OMERO) para Visores A2UI y MedVFS

> **Documento:** `cb-devops/docs/clinical_endpoints_proxy_architecture.md`  
> **Área:** Despliegue de Infraestructura, Seguridad & Enrutamiento de Servicios Clínicos  
> **Estado:** Aprobado / Guía de Despliegue y Arquitectura DevOps  
> **Componentes:** Ingress Controller (`cb-devops/k8s`), Backend BFF (`cb-svc-ai`), MCP Stack, MedVFS (`cb-vfs`), Helm Charts  

---

## 1. Visión General y Necesidad de Infraestructura

La plataforma **ColabBio** conecta entornos hospitalarios reales (o clústeres locales multi-tenant) compuestos por cuatro tipos de servidores clínicos fundamentales:

1. **HL7 FHIR R4:** Interoperabilidad clínica basada en REST (HAPI FHIR / InterSystems).
2. **OMOP CDM (PostgreSQL):** Modelado relacional para estudios de Evidencia del Mundo Real (RWE).
3. **DICOMweb / PACS (Orthanc):** Servicios de imagen médica radiológica (QIDO-RS / WADO-RS).
4. **OMERO / IMS:** Servidores de patología digital de alta resolución (WSI).

Desde el visor de patología y los componentes **A2UI** (*Agent-to-User Interface*), surge el requisito de consultar interactivamente estos sistemas para buscar pacientes, correlacionar biomarcadores y visualizar imágenes, coexistiendo con los accesos por lotes de **MedVFS** y los accesos agénticos de **LangGraph4j / MCP**.

---

## 2. Matriz de Arquitectura y Enrutamiento por Planos

```
┌────────────────────────────────────────────────────────────────────────────────────────┐
│                              FRONTEND A2UI & VISOR PATOLOGÍA                           │
└──────────────┬─────────────────────────────┬───────────────────────────┬───────────────┘
               │ 1. Búsquedas / Metadata     │ 2. Streaming Píxeles      │ 3. LLM / Tools
               ▼                             ▼                           ▼
┌──────────────────────────────┐ ┌───────────────────────┐ ┌───────────────────────────┐
│ Backend BFF (Spring Boot)    │ │ Nginx Ingress Proxy   │ │ Companion & LangGraph4j   │
│ `cb-svc-ai` / `cb-svc-parent`│ │ (Path-based Routing)  │ │ (Orquestación Agéntica)   │
└──────────────┬───────────────┘ └───────────┬───────────┘ └─────────────┬─────────────┘
               │                             │                           │ MCP (JSON-RPC)
               │                             │                           ▼
               │                             │             ┌───────────────────────────┐
               │                             │             │ Servidores MCP            │
               │                             │             │ (OMOP, DICOM, OMERO)      │
               │                             │             └─────────────┬─────────────┘
               ▼                             ▼                           ▼
┌────────────────────────────────────────────────────────────────────────────────────────┐
│                        SERVIDORES CLÍNICOS (Local Tenant / VNA Hospital)              │
│       [ HAPI FHIR ]       [ OMOP CDM Postgres ]       [ Orthanc / PACS ]    [ OMERO ]  │
└────────────────────────────────────────────────────────────────────────────────────────┘
```

### Principios de Enrutamiento DevOps:

1. **Búsquedas Semánticas A2UI (FHIR / OMOP):**
   * **Ruta:** `https://{tenant}.colabedu.org/api/v1/clinical/**` → `cb-svc-ai:8080`.
   * **Función:** El backend aplica autenticación OIDC/JWT, valida permisos de tenant, audita el acceso a datos médicos y desidentifica la información antes de entregarla al frontend.
2. **Streaming de Bioimagen y Radiología (OMERO / Orthanc):**
   * **Ruta:** `https://{tenant}.colabedu.org/webclient/**` → `omero-web:4080`.
   * **Ruta:** `https://{tenant}.colabedu.org/dicom-web/**` → `orthanc:8042`.
   * **Función:** Enrutamiento directo a través del Ingress Controller Nginx bajo el **mismo nombre de dominio** que el frontend Flutter. Esto elimina problemas de CORS y bloqueos de cookies SameSite en iframes.
3. **Plano Agéntico (MCP Stack):**
   * **Puertos Internos:** `colabbio-mcp-stack-omop:8080`, `colabbio-mcp-stack-dicom:8081`, `colabbio-mcp-stack-omero:8082`.
   * **Función:** Utilizados exclusivamente por el motor de workflows `LangGraph4j` en `cb-svc-ai`.
4. **Data Plane & Cómputo (MedVFS):**
   * **Función:** FUSE POSIX (`/mnt/medvfs`) y exportación batch (`/data/*.csv`) para jobs de Triton, SlideLab y Nextflow. No atiende tráfico web de usuario final.

---

## 3. Delimitación de Manifiestos y Configuración

```
┌──────────────────────────────────────────────────────────────────────────┐
│ 1. CONFIGURACIÓN DE TENANT / INFRAESTRUCTURA (DevOps / Helm Values)     │
│ Archivos: `cb-devops/cluster/tenants/{tenant}/values.yaml`               │
│ - Endpoints reales del hospital (VNA, OMOP DB, HAPI FHIR)                │
│ - Secrets de K8s (`k8s://{ns}/{secret}/{key}`)                          │
│ - Rutas de Ingress y certificados TLS                                    │
└────────────────────────────────────┬─────────────────────────────────────┘
                                     │ Referenciado por
                   ┌─────────────────┴─────────────────┐
                   ▼                                   ▼
┌──────────────────────────────────────┐  ┌──────────────────────────────────────┐
│ 2. MANIFIESTO DATA PLANE (MedVFS)    │  │ 3. MANIFIESTO DEL ESTUDIO (MLOps)    │
│ Archivo: `vfs.yaml` / `medvfs.yaml`  │  │ Archivo: `study.yaml`                │
│ - Fuentes clínicas requeridas        │  │ - Metadatos del estudio              │
│ - Queries SQL / Filtros FHIR         │  │ - Referencia a `vfs_config`           │
│ - Formato de salida (`/data/*.csv`)  │  │ - Imagen Docker y recursos GPU       │
│ - Referencia a secrets (`secret_ref`)│  │ - Parámetros Triton / MLflow         │
└──────────────────────────────────────┘  └──────────────────────────────────────┘
```

### Reglas de Configuración:
* **`study.yaml`:** **NO debe contener endpoints clínicos hardcodeados ni credenciales**. Debe ser completamente agnóstico y portable entre diferentes hospitales/tenants.
* **`medvfs.yaml`:** **SÍ define los endpoints y fuentes de datos**, pero siempre utilizando referencias a secretos (`secret_ref: "k8s://colabbio-prod/db-secrets/dsn"` o `env://...`).
* **Backend A2UI:** Obtiene los endpoints clínicos del tenant activo mediante el catálogo de servicios inyectado por Helm / Kubernetes ConfigMaps en el microservicio `cb-svc-ai`.

---

## 4. Configuración de Ingress de Referencia

Ejemplo de configuración en `cb-devops/k8s/medvfs-ingress.yaml` para unificar el Visor Flutter, el Backend A2UI y los servidores de imagen bajo un único host:

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: colabbio-unified-ingress
  namespace: colabbio-dev
  annotations:
    kubernetes.io/ingress.class: "nginx"
    nginx.ingress.kubernetes.io/proxy-body-size: "0"
    nginx.ingress.kubernetes.io/proxy-read-timeout: "600"
    nginx.ingress.kubernetes.io/proxy-send-timeout: "600"
spec:
  rules:
    - host: dev.colabedu.org
      http:
        paths:
          # Frontend Flutter (Visor de Patología & A2UI)
          - path: /
            pathType: Prefix
            backend:
              service:
                name: cb-path-viewer
                port:
                  number: 80
          # Backend BFF (Búsquedas Clínicas A2UI & Companion API)
          - path: /api/v1/clinical
            pathType: Prefix
            backend:
              service:
                name: cb-svc-ai
                port:
                  number: 8080
          # OMERO Web (Streaming WSI sin problemas de CORS/Cookies)
          - path: /webclient
            pathType: Prefix
            backend:
              service:
                name: omero-web
                port:
                  number: 4080
          # Orthanc DICOMweb (Streaming de cortes radiológicos)
          - path: /dicom-web
            pathType: Prefix
            backend:
              service:
                name: orthanc
                port:
                  number: 8042
```

---

## 5. Aprovisionamiento y Ciclo de Vida de los Datos Clínicos

### Modo Standalone / Demo (Despliegue Local Automatizado)
* **Bootstrap:** `colabbio-node-init.sh` o Helm `rwe-stack` despliega los pods locales de FHIR, OMOP (CloudNativePG), Orthanc y OMERO.
* **Carga de Datos:** Totalmente automatizada vía scripts de `colabbio-loaders` (Nextflow / Python), sin intervención manual:
  * `ingest_seed_cohort.sh` puebla FHIR y OMOP.
  * `convert_to_dicom.sh` envía imágenes DICOM a Orthanc.
  * `omero-importer.sh` sube archivos `.svs` gigapíxel a OMERO.

### Modo Enterprise Hospitalario (VNA / PACS Existente)
* **Zero-Copy:** No se migran ni duplican los datos hospitalarios.
* **Setup de Tenant Inicial:**
  1. **Inyección de Secretos:** Ejecución de `cb-devops/cluster/cb-secrets/load_secrets.sh --tenant <tenant-id>` para registrar credenciales del VNA hospitalario en Kubernetes.
  2. **Helm `modes/existing`:** El archivo `cb-devops/cluster/tenants/{tenant}/values.yaml` deshabilita los pods locales y redirige los servicios hacia las IPs/DNS del hospital.
  3. **Consumo por MedVFS:** Cada estudio define en su `vfs.yaml` las fuentes y consultas resolviendo los secretos mediante `k8s://`.
