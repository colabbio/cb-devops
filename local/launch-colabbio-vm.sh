#!/usr/bin/env bash
# ==============================================================================
# ColabBio VM Launcher (launch-colabbio-vm.sh)
# Lanza y auto-configura una VM de ColabBio en Multipass o KVM con 1 solo comando.
# ==============================================================================

set -euo pipefail

VM_NAME="colabbio-node"
CPUS=4
MEMORY="16G"
DISK="50G"
VFS_PATH=""
STUDY_PATH=""
DRIVER="multipass" # multipass | kvm

usage() {
    cat << EOF
Uso: $0 [opciones]

Opciones:
  --name <nombre>       Nombre de la VM (por defecto: colabbio-node)
  --cpus <num>          Número de vCPUs (por defecto: 4)
  --memory <tam>        RAM asignada (por defecto: 16G)
  --disk <tam>          Espacio en disco (por defecto: 50G)
  --vfs <ruta>          Ruta al fichero vfs.yaml del tenant (Requerido)
  --study <ruta>        Ruta al fichero study.yaml del estudio (Opcional)
  --driver <driver>     Driver de virtualización: multipass | kvm (por defecto: multipass)
  -h, --help            Muestra esta ayuda

Ejemplo:
  $0 --vfs ./cb-specs/catalog/sources/demo-hospital-vfs.yaml \\
     --study ./cb-specs/catalog/pipelines/demo-hospital-study.yaml \\
     --name vhio-breast-vm
EOF
    exit "${1:-0}"
}

# Parsear argumentos
while [[ $# -gt 0 ]]; do
    case "$1" in
        --name)
            VM_NAME="$2"
            shift 2
            ;;
        --cpus)
            CPUS="$2"
            shift 2
            ;;
        --memory)
            MEMORY="$2"
            shift 2
            ;;
        --disk)
            DISK="$2"
            shift 2
            ;;
        --vfs)
            VFS_PATH="$2"
            shift 2
            ;;
        --study)
            STUDY_PATH="$2"
            shift 2
            ;;
        --driver)
            DRIVER="$2"
            shift 2
            ;;
        -h|--help)
            usage
            ;;
        *)
            echo "Opción desconocida: $1"
            usage
            ;;
    esac
done

if [[ -z "$VFS_PATH" ]]; then
    echo "❌ Error: Debe especificar la ruta a un fichero vfs.yaml con --vfs"
    exit 1
fi

if [[ ! -f "$VFS_PATH" ]]; then
    echo "❌ Error: El fichero vfs.yaml no existe en '$VFS_PATH'"
    exit 1
fi

echo "=================================================================="
echo "🚀 Lanzando Nodo ColabBio en VM [$DRIVER]"
echo "=================================================================="
echo "• Nombre de la VM:  $VM_NAME"
echo "• Recursos:         $CPUS vCPUs, $MEMORY RAM, $DISK Disco"
echo "• vfs.yaml:         $VFS_PATH"
[[ -n "$STUDY_PATH" ]] && echo "• study.yaml:       $STUDY_PATH"
echo "------------------------------------------------------------------"

if [[ "$DRIVER" == "multipass" ]]; then
    if ! command -v multipass &> /dev/null; then
        echo "❌ Error: Multipass no está instalado en el sistema host."
        exit 1
    fi

    echo "📦 1. Creando instancia Multipass..."
    multipass launch noble --name "$VM_NAME" --cpus "$CPUS" --memory "$MEMORY" --disk "$DISK"

    echo "📁 2. Creando directorios y transfiriendo ficheros de configuración..."
    multipass exec "$VM_NAME" -- sudo mkdir -p /etc/colabbio /opt/colabbio/data
    multipass transfer "$VFS_PATH" "$VM_NAME":/tmp/vfs.yaml
    multipass exec "$VM_NAME" -- sudo mv /tmp/vfs.yaml /etc/colabbio/vfs.yaml

    if [[ -n "$STUDY_PATH" && -f "$STUDY_PATH" ]]; then
        multipass transfer "$STUDY_PATH" "$VM_NAME":/tmp/study.yaml
        multipass exec "$VM_NAME" -- sudo mv /tmp/study.yaml /etc/colabbio/study.yaml
    fi

    echo "⚙️ 3. Configurando entorno base y Java 21 en la VM..."
    multipass exec "$VM_NAME" -- sudo bash -c '
        apt-get update -qq && apt-get install -y -qq openjdk-21-jre-headless curl jq
        mkdir -p /opt/colabbio
    '

    IP=$(multipass info "$VM_NAME" --format json | jq -r ".info[\"$VM_NAME\"].ipv4[0]")

    echo "=================================================================="
    echo "✅ VM ColabBio desplegada con éxito!"
    echo "• IP Asignada:    $IP"
    echo "• Configuración:  /etc/colabbio/vfs.yaml"
    echo "• Para acceder:   multipass shell $VM_NAME"
    echo "=================================================================="
else
    echo "❌ Driver '$DRIVER' no implementado en este script directo. Use multipass o cloud-init.yaml."
    exit 1
fi
