# Análisis de Opciones de Despliegue en ColabBio

La arquitectura DevOps de `cb-devops` está diseñada con 3 niveles de despliegue que permiten cubrir múltiples escenarios, incluyendo clusters Kubernetes preexistentes, K8s en la nube y máquinas virtuales (VMs) desde cero.

A continuación, se detalla cómo está preparado el repositorio para cada caso:

## 1. Despliegue en clusters K8s preexistentes (namespaces especiales)

El repositorio utiliza **Skaffold + Helm** (definido como *Nivel 2* en `OPERATIONS.md`). 

*   **Cómo funciona:** Los manifiestos base y perfiles están en `cb-devops/cluster/skaffold.yaml` y los charts de Helm en `cb-devops/cluster/charts/`.
*   **Namespaces:** Ya viene preparado con namespaces segregados: `colabbio-dev`, `colabbio-stage` y `colabbio-prod`. 
*   **Ejecución:** Si ya tienes un cluster de K8s funcionando (como minikube, kind, o uno on-premise) y tu contexto de `kubectl` apunta a él, simplemente puedes ejecutar:
    ```bash
    cd cb-devops/cluster
    skaffold run --profile dev  # Despliega en namespace colabbio-dev
    ```

## 2. Despliegue en K8s de Cloud (Ej: Google Cloud / AWS)

El repositorio contempla la Infraestructura como Código (IaC) usando **Terraform** (definido como *Nivel 3*).

*   **Cómo funciona:** En `cb-devops/iac/` hay módulos preparados para provisionar recursos cloud reales.
*   **Qué incluye:** Tiene módulos como `gke-cluster/` (Google Kubernetes Engine), `cloudsql/` (bases de datos gestionadas para producción) y `gcs-buckets/` (almacenamiento genómico).
*   **Ejecución:** Puedes ir a los entornos (ej. `cb-devops/iac/environments/dev`), configurar tus variables en `terraform.tfvars` y hacer `terraform apply` para levantar la infraestructura y el cluster cloud desde cero. Posteriormente, puedes usar Skaffold o Terraform para instalar los Helm charts en ese cluster.

## 3. Arrancar una VM de Ubuntu (Local o Cloud) con todo automatizado

Existen dos vías principales para arrancar una máquina virtual limpia de Ubuntu 22.04+ con toda la infraestructura:

### Vía A: Script de Bootstrap para Cluster / Edge Node (La más completa)

Existe el script `cb-devops/scripts/colabbio-node-init.sh`. Este script automatiza todo el proceso para convertir una VM Ubuntu sin dependencias previas en un nodo de ColabBio:

*   Instala MicroK8s, dependencias del sistema y habilita los addons necesarios (dns, helm3, storage).
*   Soporta configuración de red mesh con **Tailscale** para interconectar múltiples VMs.
*   Configura NFS automáticamente para compartir volúmenes entre nodos si hay workers.
*   Soporta aprovisionar un nodo maestro (`--role master`), un worker normal (`--role worker`), o un worker con GPUs NVIDIA (`--role gpu-worker`).
*   **Ejecución:** En la VM limpia ejecutarías:
    ```bash
    sudo ./colabbio-node-init.sh --role master --namespace colabbio-dev --chart-path ../cluster/charts/rwe-stack
    ```

### Vía B: Modo Ligero con Docker Compose

Ideal para desarrollo local o pruebas rápidas en una VM sin el "overhead" de Kubernetes (definido como *Nivel 1*).

*   **Cómo funciona:** En `cb-devops/local/` tienes archivos `docker-compose.yml` modulares.
*   **Ejecución:** Permite levantar componentes por "perfiles", por ejemplo:
    ```bash
    cd cb-devops/local
    docker compose --profile ohdsi --profile omero up -d
    ```

---
**Conclusión:**
La arquitectura DevOps actual permite adaptar el despliegue al entorno deseado:
- **Docker Compose** para la VM de desarrollo más rápida.
- El script **`colabbio-node-init.sh`** para automatizar MicroK8s en una VM vacía.
- **Skaffold/Helm** para integrarse de forma flexible en un K8s que ya exista.
- **Terraform** para levantar toda la infraestructura en la nube.
