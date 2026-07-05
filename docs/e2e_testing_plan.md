# Plan de Implementación: Batería de Pruebas E2E (Plataforma + Tenant)

Para asegurar la robustez de ColabBio frente a regresiones, necesitamos una suite de pruebas End-to-End (E2E) que no solo valide que la infraestructura levanta correctamente, sino que verifique que un **Tenant Piloto (SlideLab+ABMIL)** puede ejecutar su pipeline de Nextflow con éxito. 

Dado que soportamos múltiples entornos (Local, Cloud, Docker Compose), proponemos una **Matriz de Testing**.

## 1. Alcance de los Tests (La Batería)

Cada ejecución de prueba (independientemente del entorno) deberá superar las siguientes aserciones (fases):

1. **Fase Infraestructura:** 
   - Verificar que los servicios Core (PostgreSQL, FHIR, OMERO, Keycloak) devuelven HTTP 200 / Status Ready.
2. **Fase Plataforma (Data Mesh):** 
   - Ejecutar la ingesta de pacientes sintéticos (`ingestion-job`).
   - Verificar que el `MedVFS Daemon` monta el sistema de archivos virtual (`/data/vfs`) correctamente.
3. **Fase Tenant (Nextflow):** 
   - Aplicar el `nextflow-runner-job.yaml` del tenant `cb-slidelab-abmil`.
   - Monitorizar el log de Nextflow y **hacer assert** de que `ABMIL_TRAIN` y `MLFLOW_REGISTER` terminan en `✔`.

---

## 2. Matriz de Entornos

Diseñaremos la suite para que el mismo test se ejecute inyectando variables de entorno distintas según el *modo*:

| Entorno | Orquestador | Preparación del Test |
| :--- | :--- | :--- |
| **Local Docker (JVM)** | `cb-devops/local` | `docker-compose up -d`. Tests atacan a `localhost`. No hay Nextflow nativo, se testea con un shell local. |
| **K8s Existente** | `cluster/modes/existing` | Se asume que KUBECONFIG ya apunta a MicroK8s. `skaffold run -p existing`. |
| **K8s Nuevo (Scratch)** | `cluster/modes/local` | El test arranca ejecutando `colabbio-node-init.sh` en una VM vacía, espera a que MicroK8s arranque, y luego despliega. |
| **Cloud Público (IaC)** | `cluster/modes/cloud` | Ejecuta `terraform apply` en GCP. A diferencia de GKE, provisiona instancias `google_compute_instance` (Ubuntu 22.04) e inyecta `colabbio-node-init.sh` vía **cloud-init** (User Data). Tras levantar MicroK8s, despliega la plataforma y la testea. |
| **Cloud Privado (OpenStack)** | `cluster/modes/openstack` | *(Desactivado / Soporte Teórico)* Mismo concepto que GCP, provisiona VMs `openstack_compute_instance_v2` inyectando el script por cloud-init. Se activará cuando dispongamos de un tenant en el BSC o similar. |
| **Virtual Appliance (KVM)** | `cluster/modes/kvm` | Arranca una imagen pre-construida `.qcow2` (KVM/QEMU) con la plataforma inyectada. Ideal para despliegues "llave en mano". |

---

## 3. Propuesta Tecnológica (Herramientas)

Para gobernar esto, propongo no reinventar la rueda y utilizar herramientas estándar de Infra-as-Code testing:

- **Scripting E2E:** Hemos implementado los tests E2E utilizando **Python (Pytest)**. Python ofrece mucha más versatilidad para parsear JSONs de Kubernetes y crear aserciones complejas que BATS.
- **CI/CD:** De momento, **no hay integración continua configurada**. Los tests se ejecutarán manualmente lanzando el script orquestador de Multipass localmente (`run_matrix.sh`).

### Estructura de Directorios
Se ha creado la carpeta `cb-devops/tests/e2e/`:
```text
cb-devops/tests/e2e/
├── test_1_core_services.py
├── test_2_tenant_nextflow.py
└── run_matrix.sh
```

---


