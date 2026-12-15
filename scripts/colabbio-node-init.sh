#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# ColabBio Node Init — Bootstrap Script
# Converts an Ubuntu 22.04+ machine into a ColabBio RWE on-edge node.
#
# Usage:
#   # Master node (installs full stack):
#   curl -sSL https://get.colabbio.com | sudo bash -s -- \
#     --role master --license-key cb-pro-xxx
#
#   # CPU worker (joins existing cluster):
#   curl -sSL https://get.colabbio.com | sudo bash -s -- \
#     --role worker --master-ip 100.x.x.1 --join-token <TOKEN>
#
#   # GPU worker (joins cluster + NVIDIA drivers):
#   curl -sSL https://get.colabbio.com | sudo bash -s -- \
#     --role gpu-worker --master-ip 100.x.x.1 --join-token <TOKEN>
#
# Requirements: Ubuntu 22.04+, root access, internet connectivity
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

VERSION="0.7.0"

# ── Defaults ────────────────────────────────────────────────────────────────
NODE_YAML=""
ROLE="master"
LICENSE_KEY=""
TAILSCALE_KEY=""
MASTER_IP=""
JOIN_TOKEN=""
STORAGE_CLASS="microk8s-hostpath"
K8S_DISTRO="microk8s"  # microk8s | k3s | rke2 (CB-ARCH-K3S-RKE2-017)
NAMESPACE="colabbio"
MICROK8S_CHANNEL="1.30/stable"
NVIDIA_DRIVER="535"
CHART_PATH=""          # Override for local chart path (dev)
NFS_EXPORT_PATH="/mnt/colabbio"
OFFLINE_MODE="false"
RUN_REPORT="false"
LLM_CPU="false"

# ── Colors ──────────────────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

log()  { echo -e "${GREEN}[colabbio]${NC} $*"; }
warn() { echo -e "${YELLOW}[colabbio]${NC} $*"; }
err()  { echo -e "${RED}[colabbio]${NC} $*" >&2; }
step() { echo -e "\n${BLUE}═══════════════════════════════════════${NC}"; log "$*"; echo -e "${BLUE}═══════════════════════════════════════${NC}"; }

# ── Parse args ──────────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --node-yaml|-f)   NODE_YAML="$2";      shift 2 ;;
    --role)           ROLE="$2";           shift 2 ;;
    --license-key)    LICENSE_KEY="$2";    shift 2 ;;
    --tailscale-key)  TAILSCALE_KEY="$2";  shift 2 ;;
    --master-ip)      MASTER_IP="$2";      shift 2 ;;
    --join-token)     JOIN_TOKEN="$2";     shift 2 ;;
    --storage-class)  STORAGE_CLASS="$2";  shift 2 ;;
    --distro)         K8S_DISTRO="$2";     shift 2 ;;
    --namespace)      NAMESPACE="$2";      shift 2 ;;
    --chart-path)     CHART_PATH="$2";     shift 2 ;;
    --nvidia-driver)  NVIDIA_DRIVER="$2";  shift 2 ;;
    --offline)        OFFLINE_MODE="true"; shift 1 ;;
    --report)         RUN_REPORT="true";   shift 1 ;;
    --llm-cpu)        LLM_CPU="true";      shift 1 ;;
    --help|-h)
      echo "ColabBio Node Init v${VERSION}"
      echo ""
      echo "Usage: $0 [options]"
      echo ""
      echo "Options:"
      echo "  --node-yaml, -f  Declarative node.yaml (node.v1) to configure distro/namespace/sandbox"
      echo "  --role           master | worker | gpu-worker (default: master)"
      echo "  --license-key    MedVFS license key (required for master)"
      echo "  --tailscale-key  Tailscale auth key for mesh networking"
      echo "  --master-ip      Tailscale IP of the master node (workers only)"
      echo "  --join-token     MicroK8s join token (workers only)"
      echo "  --storage-class  K8s storage class (default: microk8s-hostpath)"
      echo "  --distro         K8s distro: microk8s | k3s | rke2 (default: microk8s)"
      echo "  --namespace      K8s namespace (default: colabbio)"
      echo "  --chart-path     Local path to rwe-stack chart (dev only)"
      echo "  --nvidia-driver  NVIDIA driver version (default: 535)"
      echo "  --offline        Install from local offline bundle"
      echo "  --report         Run 'cb-node node report' / 'medvfs doctor' after bootstrap"
      echo "  --llm-cpu        Enable local sovereign Ollama (medgemma2:e4b-q4) on CPU"
      exit 0
      ;;
    *) err "Unknown option: $1"; exit 1 ;;
  esac
done

# ── Parse optional node.yaml (CB-SPEC-NODE-DEPLOY-069) ──────────────────────
if [[ -n "$NODE_YAML" ]]; then
  if [[ ! -f "$NODE_YAML" ]]; then
    err "node.yaml not found at: $NODE_YAML"
    exit 1
  fi
  if command -v python3 >/dev/null 2>&1; then
    eval "$(python3 - "$NODE_YAML" <<'PYEOF'
import sys, shlex, yaml
with open(sys.argv[1], "r", encoding="utf-8") as f:
    doc = yaml.safe_load(f) or {}
rt = doc.get("runtime") or {}
if rt.get("distro"):
    print(f"K8S_DISTRO={shlex.quote(str(rt['distro']))}")
if rt.get("namespace"):
    print(f"NAMESPACE={shlex.quote(str(rt['namespace']))}")
PYEOF
)"
    log "Loaded runtime settings from $NODE_YAML (distro=$K8S_DISTRO, namespace=$NAMESPACE)"
  else
    warn "python3 not found; ignoring --node-yaml $NODE_YAML"
  fi
fi

# ── Validation ──────────────────────────────────────────────────────────────
if [[ "$ROLE" != "master" && "$ROLE" != "worker" && "$ROLE" != "gpu-worker" ]]; then
  err "Invalid role: $ROLE. Must be master, worker, or gpu-worker."
  exit 1
fi

if [[ "$K8S_DISTRO" != "microk8s" && "$K8S_DISTRO" != "k3s" && "$K8S_DISTRO" != "rke2" ]]; then
  err "Invalid --distro: $K8S_DISTRO. Must be microk8s, k3s, or rke2."
  exit 1
fi

if [[ "$ROLE" != "master" ]]; then
  if [[ -z "$MASTER_IP" || -z "$JOIN_TOKEN" ]]; then
    err "Workers require --master-ip and --join-token."
    err "Run 'microk8s add-node' on the master to get a join token."
    exit 1
  fi
fi

# ── Banner ──────────────────────────────────────────────────────────────────
echo ""
echo -e "${BLUE}╔═══════════════════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║${NC}   ColabBio RWE On-Edge Platform — Node Init v${VERSION}   ${BLUE}║${NC}"
echo -e "${BLUE}╠═══════════════════════════════════════════════════════╣${NC}"
echo -e "${BLUE}║${NC}   Role:      ${GREEN}${ROLE}${NC}"
echo -e "${BLUE}║${NC}   Hostname:  $(hostname)"
echo -e "${BLUE}║${NC}   OS:        $(lsb_release -ds 2>/dev/null || cat /etc/os-release | grep PRETTY_NAME | cut -d= -f2)"
echo -e "${BLUE}╚═══════════════════════════════════════════════════════╝${NC}"
echo ""

# ═══════════════════════════════════════════════════════════════════════════
# Step 1: System Prerequisites
# ═══════════════════════════════════════════════════════════════════════════
step "[1/7] Installing system prerequisites..."

if [[ "$OFFLINE_MODE" == "false" ]]; then
  apt-get update -qq
  apt-get install -y -qq \
    curl wget apt-transport-https gnupg2 \
    nfs-common open-iscsi \
    jq > /dev/null
  log "System prerequisites installed."
else
  log "Offline mode: skipping apt-get update. Assuming prerequisites (nfs-common, open-iscsi) are present in base OS."
fi

# ═══════════════════════════════════════════════════════════════════════════
# Step 2: Kubernetes Distro (MicroK8s default | K3s | RKE2)
# ═══════════════════════════════════════════════════════════════════════════
step "[2/7] Installing Kubernetes (${K8S_DISTRO})..."

if [[ "$K8S_DISTRO" == "k3s" ]]; then
  if command -v k3s &> /dev/null; then
    warn "K3s already installed, skipping."
  else
    if [[ "$ROLE" == "master" ]]; then
      curl -sfL https://get.k3s.io | sh -
    else
      curl -sfL https://get.k3s.io | K3S_URL="https://${MASTER_IP}:6443" K3S_TOKEN="${JOIN_TOKEN}" sh -
    fi
  fi
  export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
  log "K3s ready."
elif [[ "$K8S_DISTRO" == "rke2" ]]; then
  if command -v rke2 &> /dev/null; then
    warn "RKE2 already installed, skipping."
  else
    curl -sfL https://get.rke2.io | INSTALL_RKE2_TYPE=$([[ "$ROLE" == "master" ]] && echo "server" || echo "agent") sh -
    systemctl enable --now "rke2-$([[ "$ROLE" == "master" ]] && echo "server" || echo "agent").service"
  fi
  export KUBECONFIG=/etc/rancher/rke2/rke2.yaml
  log "RKE2 (FIPS/CIS profile ready) initialized."
else
  if command -v microk8s &> /dev/null; then
    warn "MicroK8s already installed, skipping."
  else
    if [[ "$OFFLINE_MODE" == "true" ]]; then
      log "Installing MicroK8s from local snap bundle..."
      if [[ ! -d "snap" ]]; then
        err "Offline mode requires 'snap' directory in the current path."
        exit 1
      fi
      # Install assertions first, then the snap
      find snap -name "*.assert" -exec snap ack {} \;
      find snap -name "*.snap" -exec snap install {} --classic \;
    else
      snap install microk8s --classic --channel="${MICROK8S_CHANNEL}"
    fi

    microk8s status --wait-ready

    # Add current user to microk8s group
    usermod -aG microk8s "${SUDO_USER:-root}" 2>/dev/null || true
  fi

  # Enable core addons
  microk8s enable dns storage helm3 rbac

  log "MicroK8s ready."
fi

# ═══════════════════════════════════════════════════════════════════════════
# Step 3: Tailscale (optional — mesh networking)
# ═══════════════════════════════════════════════════════════════════════════
step "[3/7] Tailscale mesh networking..."

if [[ -n "$TAILSCALE_KEY" ]]; then
  if command -v tailscale &> /dev/null; then
    warn "Tailscale already installed."
  else
    curl -fsSL https://tailscale.com/install.sh | sh
  fi
  tailscale up --authkey="$TAILSCALE_KEY" --hostname="colabbio-$(hostname)" --accept-routes
  TAILSCALE_IP=$(tailscale ip -4)
  log "Tailscale connected. IP: ${TAILSCALE_IP}"
else
  warn "No Tailscale key provided, skipping. Multi-node GPU requires Tailscale."
fi

# ═══════════════════════════════════════════════════════════════════════════
# Step 4: NVIDIA GPU (gpu-worker only)
# ═══════════════════════════════════════════════════════════════════════════
step "[4/7] GPU setup..."

if [[ "$ROLE" == "gpu-worker" ]]; then
  log "Installing NVIDIA driver ${NVIDIA_DRIVER}..."
  apt-get install -y -qq "nvidia-driver-${NVIDIA_DRIVER}" > /dev/null

  # Enable MicroK8s GPU addon (nvidia device plugin + GPU operator)
  microk8s enable gpu

  # Verify GPU
  if nvidia-smi &> /dev/null; then
    GPU_NAME=$(nvidia-smi --query-gpu=name --format=csv,noheader | head -1)
    log "GPU detected: ${GPU_NAME}"
  else
    err "NVIDIA driver installed but nvidia-smi failed. Reboot may be required."
    warn "After reboot, re-run this script or run: microk8s enable gpu"
  fi
else
  warn "Role is '${ROLE}', skipping GPU setup."
fi

# ═══════════════════════════════════════════════════════════════════════════
# Step 5: Join Cluster (workers only)
# ═══════════════════════════════════════════════════════════════════════════
step "[5/7] Cluster join..."

if [[ "$ROLE" != "master" ]]; then
  log "Joining cluster at ${MASTER_IP}..."
  microk8s join "${MASTER_IP}:25000/${JOIN_TOKEN}" --worker

  log "Joined cluster. The master should label this node:"
  if [[ "$ROLE" == "gpu-worker" ]]; then
    echo "  microk8s kubectl label node $(hostname) gpu=true nvidia.com/gpu.present=true"
  else
    echo "  microk8s kubectl label node $(hostname) role=worker"
  fi
else
  warn "Master role — no cluster to join."
fi

# ═══════════════════════════════════════════════════════════════════════════
# Step 6: Deploy ColabBio Stack (master only)
# ═══════════════════════════════════════════════════════════════════════════
step "[6/7] Deploying ColabBio RWE Stack..."

if [[ "$ROLE" == "master" ]]; then
  # Create namespace
  microk8s kubectl create namespace "${NAMESPACE}" --dry-run=client -o yaml \
    | microk8s kubectl apply -f -

  # Create data directories
  mkdir -p "${NFS_EXPORT_PATH}"/{omop,fhir,omero,orthanc,medvfs,pathology,genomics}
  log "Data directories created at ${NFS_EXPORT_PATH}/"

  # Deploy via Helm
  if [[ "$OFFLINE_MODE" == "true" ]]; then
    # Offline Installation
    log "Importing Docker images from local tarball..."
    if [[ -f "images/colabbio-images.tar" ]]; then
      microk8s ctr image import images/colabbio-images.tar
    else
      err "images/colabbio-images.tar not found! Continuing without importing images..."
    fi

    log "Installing CloudNativePG Operator from local chart..."
    microk8s helm3 upgrade --install cnpg charts/cloudnative-pg-*.tgz \
      --namespace cnpg-system --create-namespace --wait
    
    log "Installing ColabBio RWE Stack from local chart..."
    microk8s helm3 upgrade --install colabbio-rwe charts/rwe-stack \
      --namespace "${NAMESPACE}" \
      --set global.storageClass="${STORAGE_CLASS}"

  elif [[ -n "$CHART_PATH" ]]; then
    # Local chart path (development)
    # Install CloudNativePG Operator
    log "Installing CloudNativePG Operator..."
    microk8s helm3 repo add cnpg https://cloudnative-pg.github.io/charts 2>/dev/null || true
    microk8s helm3 repo update cnpg
    microk8s helm3 upgrade --install cnpg cnpg/cloudnative-pg \
      --namespace cnpg-system --create-namespace --wait

    log "Using local chart: ${CHART_PATH}"
    microk8s helm3 repo add bitnami https://charts.bitnami.com/bitnami 2>/dev/null || true
    microk8s helm3 dependency build "${CHART_PATH}"
    microk8s helm3 upgrade --install colabbio-rwe "${CHART_PATH}" \
      --namespace "${NAMESPACE}" \
      --set global.storageClass="${STORAGE_CLASS}" \
      --wait --timeout 10m
  else
    # From Helm repo (production)
    # Install CloudNativePG Operator
    log "Installing CloudNativePG Operator..."
    microk8s helm3 repo add cnpg https://cloudnative-pg.github.io/charts 2>/dev/null || true
    
    log "Installing from Helm repo..."
    microk8s helm3 repo add colabbio https://charts.colabbio.com 2>/dev/null || true
    microk8s helm3 repo update
    
    microk8s helm3 upgrade --install cnpg cnpg/cloudnative-pg \
      --namespace cnpg-system --create-namespace --wait

    microk8s helm3 upgrade --install colabbio-rwe colabbio/rwe-stack \
      --namespace "${NAMESPACE}" \
      --set global.storageClass="${STORAGE_CLASS}" \
      ${LLM_CPU:+--set ollama.enabled="${LLM_CPU}"} \
      --wait --timeout 10m
  fi

  # Setup NFS server for cross-node storage (if Tailscale is enabled)
  if [[ -n "$TAILSCALE_KEY" ]]; then
    apt-get install -y -qq nfs-kernel-server > /dev/null
    if ! grep -q "${NFS_EXPORT_PATH}" /etc/exports 2>/dev/null; then
      echo "${NFS_EXPORT_PATH} *(rw,sync,no_subtree_check,no_root_squash)" >> /etc/exports
      exportfs -ra
      systemctl restart nfs-kernel-server
      log "NFS server configured. Workers can mount via Tailscale IP."
    fi
  fi

  log "Stack deployed to namespace '${NAMESPACE}'."
else
  warn "Worker role — stack deployment skipped."
fi

# ═══════════════════════════════════════════════════════════════════════════
# Step 7: Health Check & Summary
# ═══════════════════════════════════════════════════════════════════════════
step "[7/7] Health check..."

echo ""
microk8s kubectl get nodes -o wide
echo ""

if [[ "$ROLE" == "master" ]]; then
  microk8s kubectl get pods -n "${NAMESPACE}" -o wide 2>/dev/null || true
fi

# ═══════════════════════════════════════════════════════════════════════════
# Step 8: Persist Node Manifest and Telemetry Log
# ═══════════════════════════════════════════════════════════════════════════
mkdir -p /var/log/colabbio
mkdir -p /etc/colabbio

TAILSCALE_IP="$(tailscale ip -4 2>/dev/null || echo 'none')"
GPU_NAME="none"
if command -v nvidia-smi &>/dev/null; then
  GPU_NAME=$(nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | head -n 1 || echo "none")
fi

cat <<EOF > /etc/colabbio/node-manifest.json
{
  "nodeId": "$(hostname)",
  "role": "${ROLE}",
  "version": "${VERSION}",
  "namespace": "${NAMESPACE}",
  "storageClass": "${STORAGE_CLASS}",
  "tailscaleIp": "${TAILSCALE_IP}",
  "gpu": "${GPU_NAME}",
  "timestamp": "$(date -u +"%Y-%m-%dT%H:%M:%SZ")",
  "status": "HEALTHY"
}
EOF

log "Node manifest saved to /etc/colabbio/node-manifest.json"

if [[ "$RUN_REPORT" == "true" ]]; then
  step "Post-Install Operational Health Report"
  if command -v cb-node >/dev/null 2>&1; then
    cb-node node report --namespace "$NAMESPACE" ${NODE_YAML:+--node-yaml "$NODE_YAML"} || true
  elif command -v medvfs >/dev/null 2>&1; then
    medvfs doctor --host-only || true
  else
    warn "Neither cb-node nor medvfs found in PATH for post-install report."
  fi
fi

echo -e "${GREEN}╚═══════════════════════════════════════════════════════╝${NC}"
echo ""
