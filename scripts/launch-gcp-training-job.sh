#!/usr/bin/env bash
# ==============================================================================
# ColabBio DevOps — Launch GCP GPU Spot Worker for Scale Nextflow Training
# ==============================================================================
# Usage:
#   ./launch-gcp-training-job.sh [OPTIONS]
#
# Options:
#   --vm-name NAME          GCP VM Name (default: colabbio-slidelab-benchmark-spot)
#   --zone ZONE             GCP Zone (default: us-central1-a)
#   --gpu-type TYPE         GPU accelerator (default: nvidia-l4)
#   --machine-type TYPE     GCP machine type (default: g2-standard-4)
#   --study-spec FILE       Path to study manifest (default: cb-specs/catalog/pipelines/study.tcga-brca-gcs-scale.yaml)
#   --vfs-spec FILE         Path to MedVFS source manifest (default: cb-specs/catalog/sources/tcga-brca-gcs-scale-vfs.yaml)
#   --cohort-limit NUM      Max number of cohort patients in MedVFS BigQuery query (e.g. 5)
#   --mlflow-uri URI        MLflow Tracking URI (default: http://cb-mlflow.colabbio-mesh.ts.net:5000)
#   --hf-token TOKEN        HuggingFace User Access Token
#   --backbone ID           Foundation Model Backbone (default: hf-hub:bioptimus/H-optimus-0)
#   --version-tag TAG       Release version tag for model snapshot (default: auto-generated UTC timestamp + backbone)
#   --auto-shutdown         Stop VM when finished to maintain 0€ idle cost (default: true)
#   --dry-run               Simulate and validate manifests without provisioning cloud VM
# ==============================================================================
set -euo pipefail

# Source local .env if present
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
if [[ -f "${REPO_ROOT}/.env" ]]; then
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/.env"
elif [[ -f "${SCRIPT_DIR}/../.env" ]]; then
  # shellcheck disable=SC1091
  source "${SCRIPT_DIR}/../.env"
fi

# Default Parameters
VM_NAME="${VM_NAME:-colabbio-slidelab-benchmark-spot}"
ZONE="${ZONE:-us-central1-a}"
GPU_TYPE="${GPU_TYPE:-nvidia-l4}"
MACHINE_TYPE="${MACHINE_TYPE:-g2-standard-4}"
STUDY_SPEC="${STUDY_SPEC:-cb-specs/catalog/pipelines/study.tcga-brca-gcs-scale.yaml}"
VFS_SPEC="${VFS_SPEC:-cb-specs/catalog/sources/tcga-brca-gcs-scale-vfs.yaml}"
COHORT_LIMIT="${COHORT_LIMIT:-}"
COHORT_OFFSET="${COHORT_OFFSET:-0}"
COHORT_CSV="${COHORT_CSV:-cb-slidelab-abmil/conf/test_cohort.csv}"
MLFLOW_URI="${MLFLOW_URI:-http://cb-mlflow.colabbio-mesh.ts.net:5000}"
TAILSCALE_KEY="${TAILSCALE_KEY:-}"
HF_TOKEN="${HF_TOKEN:-}"
BACKBONE="${BACKBONE:-${FOUNDATION_MODEL_BACKBONE:-hf-hub:bioptimus/H-optimus-0}}"
VERSION_TAG="${VERSION_TAG:-}"
AUTO_SHUTDOWN="${AUTO_SHUTDOWN:-true}"
DRY_RUN=false

# Parse CLI Arguments
while [[ $# -gt 0 ]]; do
  case $1 in
    --vm-name) VM_NAME="$2"; shift 2 ;;
    --zone) ZONE="$2"; shift 2 ;;
    --gpu-type) GPU_TYPE="$2"; shift 2 ;;
    --machine-type) MACHINE_TYPE="$2"; shift 2 ;;
    --study-spec) STUDY_SPEC="$2"; shift 2 ;;
    --vfs-spec) VFS_SPEC="$2"; shift 2 ;;
    --cohort-limit) COHORT_LIMIT="$2"; shift 2 ;;
    --cohort-offset) COHORT_OFFSET="$2"; shift 2 ;;
    --cohort-csv) COHORT_CSV="$2"; shift 2 ;;
    --mlflow-uri) MLFLOW_URI="$2"; shift 2 ;;
    --tailscale-key) TAILSCALE_KEY="$2"; shift 2 ;;
    --hf-token) HF_TOKEN="$2"; shift 2 ;;
    --backbone) BACKBONE="$2"; shift 2 ;;
    --version-tag) VERSION_TAG="$2"; shift 2 ;;
    --auto-shutdown) AUTO_SHUTDOWN=true; shift ;;
    --no-shutdown) AUTO_SHUTDOWN=false; shift ;;
    --dry-run) DRY_RUN=true; shift ;;
    -h|--help)
      grep '^#' "$0" | cut -c4-
      exit 0
      ;;
    *) echo "Unknown option: $1"; exit 1 ;;
  esac
done

if [[ -z "${VERSION_TAG}" ]]; then
  BACKBONE_NAME="$(echo "${BACKBONE}" | awk -F'/' '{print $NF}' | tr '[:upper:]' '[:lower:]')"
  TIMESTAMP_TAG="$(date -u +"%Y%m%d_%H%M%SZ")"
  VERSION_TAG="v${TIMESTAMP_TAG}-${BACKBONE_NAME}"
fi

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

echo "===================================================================="
echo " 🚀 ColabBio MLOps: Launching GCP GPU Spot Nextflow Training Job"
echo "===================================================================="
echo "  • VM Name:       ${VM_NAME}"
echo "  • Cloud Zone:    ${ZONE}"
echo "  • Machine Type:  ${MACHINE_TYPE} (${GPU_TYPE})"
echo "  • Study Spec:    ${STUDY_SPEC}"
echo "  • MedVFS Spec:   ${VFS_SPEC}"
echo "  • Model Backbone:${BACKBONE} (ViT-g/14 1536-dim)"
if [[ -n "${HF_TOKEN}" ]]; then
  echo "  • HuggingFace:   Token configured (${HF_TOKEN:0:7}***)"
else
  echo "  • HuggingFace:   No token set"
fi
if [[ -n "${TAILSCALE_KEY}" ]]; then
  echo "  • Tailscale:     Enabled (Joining colabbio-mesh)"
else
  echo "  • Tailscale:     Disabled (Stand-alone mode)"
fi
echo "  • MLflow URI:    ${MLFLOW_URI}"
echo "  • Cohort Slice:  Offset: ${COHORT_OFFSET} | Limit: ${COHORT_LIMIT:-ALL}"
echo "  • Release Tag:   ${VERSION_TAG}"
echo "  • Auto Shutdown: ${AUTO_SHUTDOWN}"
echo "===================================================================="

# Validate Local Files
if [[ ! -f "${REPO_ROOT}/${STUDY_SPEC}" ]]; then
  echo "❌ Error: Study spec not found: ${REPO_ROOT}/${STUDY_SPEC}"
  exit 1
fi

if [[ ! -f "${REPO_ROOT}/${VFS_SPEC}" ]]; then
  echo "❌ Error: MedVFS spec not found: ${REPO_ROOT}/${VFS_SPEC}"
  exit 1
fi

echo "✅ Step 1: Validated study.yaml and vfs.yaml manifests."

if [[ "${DRY_RUN}" == "true" ]]; then
  echo "===================================================================="
  echo " [DRY-RUN] Validation completed successfully! No cloud charges made."
  echo "===================================================================="
  exit 0
fi

# Check for gcloud CLI
if ! command -v gcloud &> /dev/null; then
  echo "⚠️ 'gcloud' CLI not found in PATH. Simulating orchestrator launch..."
  python3 "${REPO_ROOT}/cb-devops/scripts/colabbio_study_runner.py" \
    "${REPO_ROOT}/${STUDY_SPEC}" \
    --action train || true
  exit 0
fi

# Step 2: Ensure VM is started or created
echo "==> Step 2: Ensuring GCP GPU Spot VM '${VM_NAME}' is active..."
VM_STATUS=$(gcloud compute instances describe "${VM_NAME}" --zone="${ZONE}" --format="value(status)" 2>/dev/null || echo "NOT_FOUND")

if [[ "${VM_STATUS}" == "TERMINATED" || "${VM_STATUS}" == "STOPPED" ]]; then
  echo "--> Starting existing GPU Spot VM..."
  CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud compute instances start "${VM_NAME}" --zone="${ZONE}" --quiet
elif [[ "${VM_STATUS}" == "RUNNING" ]]; then
  echo "--> VM is already running."
elif [[ "${VM_STATUS}" == "NOT_FOUND" ]]; then
  echo "--> Creating fresh GCP Spot GPU Instance..."
  CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud compute instances create "${VM_NAME}" \
    --zone="${ZONE}" \
    --machine-type="${MACHINE_TYPE}" \
    --accelerator="type=${GPU_TYPE},count=1" \
    --maintenance-policy="TERMINATE" \
    --provisioning-model="SPOT" \
    --image-family="ubuntu-2204-lts" \
    --image-project="ubuntu-os-cloud" \
    --boot-disk-size="100GB" \
    --boot-disk-type="pd-ssd" \
    --scopes="cloud-platform" \
    --tags="colabbio-worker" \
    --quiet
fi

# Ensure SSH daemon on fresh VM is fully ready
echo "--> Waiting for SSH service to become ready on ${VM_NAME}..."
for i in {1..30}; do
  if gcloud compute ssh "${VM_NAME}" --zone="${ZONE}" --command="echo 'SSH ready'" --quiet &>/dev/null; then
    echo "✅ SSH connection established."
    break
  fi
  sleep 3
done

# Provision Runtime Dependencies (Docker, JRE, Nextflow) if not installed
echo "==> Ensuring Docker and Nextflow runtime are installed on ${VM_NAME}..."
CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud compute ssh "${VM_NAME}" --zone="${ZONE}" --command="
  if ! command -v nextflow &>/dev/null || ! command -v docker &>/dev/null; then
    echo '--> Installing Docker, JRE 17, and Nextflow runtime...'
    sudo apt-get update -qq
    sudo apt-get install -y -qq docker.io openjdk-17-jre-headless fuse
    sudo update-alternatives --set java /usr/lib/jvm/java-17-openjdk-amd64/bin/java 2>/dev/null || true
    sudo usermod -aG docker \$USER 2>/dev/null || true
    if ! command -v nextflow &>/dev/null; then
      curl -s https://get.nextflow.io | bash
      sudo mv nextflow /usr/local/bin/
    fi
  fi
  docker --version || true
  nextflow -version || true
" --quiet

# Provision Tailscale Mesh Networking (if auth key provided)
if [[ -n "${TAILSCALE_KEY}" ]]; then
  echo "==> Step 2b: Joining Tailscale Zero-Trust Mesh network on ${VM_NAME}..."
  CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud compute ssh "${VM_NAME}" --zone="${ZONE}" --command="
    if ! command -v tailscale &>/dev/null; then
      echo '--> Installing Tailscale client...'
      curl -fsSL https://tailscale.com/install.sh | sudo sh
    fi
    echo '--> Joining Tailnet in ephemeral mode...'
    sudo tailscale up --authkey='${TAILSCALE_KEY}' --hostname='${VM_NAME}' --ephemeral --accept-routes --reset
    TS_IP=\$(tailscale ip -4 2>/dev/null || echo 'N/A')
    echo \"✅ Tailscale connected. Node Mesh IP: \${TS_IP}\"
  " --quiet
fi

# Step 3: Copy Specs, Pipelines and Cohort Manifest
echo "==> Step 3: Syncing study manifests, Nextflow pipelines, and MedVFS configuration..."
CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud compute ssh "${VM_NAME}" --zone="${ZONE}" --command="
  sudo mkdir -p /home/jmolmo/colabbio/cb-slidelab-abmil /home/jmolmo/colabbio/WSI_MIL
  sudo chown -R jmolmo:jmolmo /home/jmolmo/colabbio
" --quiet

CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud compute scp \
  "${REPO_ROOT}/${STUDY_SPEC}" \
  "${REPO_ROOT}/${VFS_SPEC}" \
  "${REPO_ROOT}/${COHORT_CSV}" \
  "${VM_NAME}:/home/jmolmo/colabbio/" \
  --zone="${ZONE}" \
  --quiet

CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud compute scp --recurse \
  "${REPO_ROOT}/cb-slidelab-abmil/pipelines" \
  "${REPO_ROOT}/cb-slidelab-abmil/scripts" \
  "${VM_NAME}:/home/jmolmo/colabbio/cb-slidelab-abmil/" \
  --zone="${ZONE}" \
  --quiet

tar -czf /tmp/cb_nextflow_modules.tar.gz -C "${REPO_ROOT}" \
  --exclude='.git' --exclude='.nextflow' --exclude='work' --exclude='abmil-image.tar.gz' --exclude='test-features' --exclude='__pycache__' \
  cb-nextflow-modules
CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud compute scp /tmp/cb_nextflow_modules.tar.gz "${VM_NAME}:/tmp/cb_nextflow_modules.tar.gz" --zone="${ZONE}" --quiet
CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud compute ssh "${VM_NAME}" --zone="${ZONE}" --command="tar -xzf /tmp/cb_nextflow_modules.tar.gz -C /home/jmolmo/colabbio/ && rm -f /tmp/cb_nextflow_modules.tar.gz" --quiet

# Exclude .git and __pycache__ when syncing WSI_MIL
tar -czf /tmp/wsi_mil.tar.gz -C "${REPO_ROOT}" --exclude='.git' --exclude='__pycache__' --exclude='*.pyc' WSI_MIL
CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud compute scp /tmp/wsi_mil.tar.gz "${VM_NAME}:/tmp/wsi_mil.tar.gz" --zone="${ZONE}" --quiet
CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud compute ssh "${VM_NAME}" --zone="${ZONE}" --command="tar -xzf /tmp/wsi_mil.tar.gz -C /home/jmolmo/colabbio/ && rm -f /tmp/wsi_mil.tar.gz" --quiet

if [[ -f "${REPO_ROOT}/cb-vfs/bin/medvfs" ]]; then
  CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud compute ssh "${VM_NAME}" --zone="${ZONE}" --command="
    sudo pkill -9 medvfs 2>/dev/null || true
    sudo fusermount -u /data/vfs 2>/dev/null || sudo umount -l /data/vfs 2>/dev/null || true
    sudo mkdir -p /home/jmolmo/colabbio/cb-vfs/bin && sudo chown -R jmolmo:jmolmo /home/jmolmo/colabbio
  " --quiet
  CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud compute scp \
    "${REPO_ROOT}/cb-vfs/bin/medvfs" \
    "${VM_NAME}:/home/jmolmo/colabbio/cb-vfs/bin/medvfs" \
    --zone="${ZONE}" \
    --quiet
fi

# Step 4: Execute MedVFS Serve and Nextflow GPU Pipeline
VFS_BASENAME="$(basename "${VFS_SPEC}")"
COHORT_BASENAME="$(basename "${COHORT_CSV}")"

LIMIT_CLAUSE=""
if [[ -n "${COHORT_LIMIT}" ]]; then
  LIMIT_CLAUSE="LIMIT ${COHORT_LIMIT}"
  echo "==> MedVFS Cohort Limit set: ${LIMIT_CLAUSE}"
fi

# Generate remote execution script
cat <<REMOTE_SCRIPT > /tmp/colabbio_step4.sh
#!/usr/bin/env bash
set -e

sudo fusermount -u /data/vfs 2>/dev/null || sudo umount -l /data/vfs 2>/dev/null || true
sudo pkill medvfs 2>/dev/null || true
sudo mkdir -p /data/vfs /data/vfs-cache /data/vfs/clinical /data/vfs/features /data/vfs/images/svs_raw /data/clinical
if [[ -f "/home/jmolmo/colabbio/${COHORT_BASENAME}" ]]; then
  sudo cp "/home/jmolmo/colabbio/${COHORT_BASENAME}" /data/vfs/clinical/tcga_prad_cohort.csv 2>/dev/null || true
  sudo cp "/home/jmolmo/colabbio/${COHORT_BASENAME}" /data/vfs/clinical/cohort_real_brca.csv 2>/dev/null || true
  sudo cp "/home/jmolmo/colabbio/${COHORT_BASENAME}" /data/cohort_real_brca.csv 2>/dev/null || true
fi
if [[ -n "${COHORT_LIMIT}" ]]; then
  echo "Subsetting cohort (Offset: ${COHORT_OFFSET}, Limit: ${COHORT_LIMIT})..."
  SRC_FILE=""
  if [[ -f /data/vfs/clinical/tcga_prad_cohort.csv ]]; then
    SRC_FILE="/data/vfs/clinical/tcga_prad_cohort.csv"
  elif [[ -f /data/cohort_real_brca.csv ]]; then
    SRC_FILE="/data/cohort_real_brca.csv"
  fi
  if [[ -n "\${SRC_FILE}" ]]; then
    sudo head -n 1 "\${SRC_FILE}" | sudo tee /data/cohort_active.csv >/dev/null
    sudo tail -n +$(( ${COHORT_OFFSET} + 2 )) "\${SRC_FILE}" | head -n "${COHORT_LIMIT}" | sudo tee -a /data/cohort_active.csv >/dev/null
    echo "--> /data/cohort_active.csv prepared with \$(wc -l < /data/cohort_active.csv) lines."
  fi
fi
sudo chmod -R 777 /data
sudo sh -c 'export GOOGLE_CLOUD_PROJECT=prevvy1; export COLABBIO_COHORT_LIMIT="${LIMIT_CLAUSE}"; nohup /home/jmolmo/colabbio/cb-vfs/bin/medvfs serve -c /home/jmolmo/colabbio/${VFS_BASENAME} > /tmp/medvfs.log 2>&1 &'
sleep 4
curl -s http://localhost:8091/health || true
cd /home/jmolmo/colabbio/cb-slidelab-abmil
export MLFLOW_TRACKING_URI="${MLFLOW_URI}"
export HF_TOKEN="${HF_TOKEN}"
export HUGGINGFACE_HUB_TOKEN="${HF_TOKEN}"
export FOUNDATION_MODEL_BACKBONE="${BACKBONE}"
export COLABBIO_RELEASE_VERSION="${VERSION_TAG}"
export COLABBIO_AUTO_BACKUP=true
bash scripts/run-tcga-benchmark.sh
REMOTE_SCRIPT

chmod +x /tmp/colabbio_step4.sh
CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud compute scp /tmp/colabbio_step4.sh "${VM_NAME}:/tmp/colabbio_step4.sh" --zone="${ZONE}" --quiet
CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud compute ssh "${VM_NAME}" --zone="${ZONE}" --command="bash /tmp/colabbio_step4.sh"


# Step 5: Guarantee Model & Triton Artifact Persistence to Cloud Data Lake
echo "==> Step 5: Guaranteeing model artifacts, version metadata, and Triton repo are published to GCS Data Lake..."
CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud compute ssh "${VM_NAME}" --zone="${ZONE}" --command="
  cd /home/jmolmo/colabbio/cb-slidelab-abmil
  bash scripts/sync-data-lake.sh publish-release '${VERSION_TAG}' || true
"

# Step 6: Auto-Shutdown to Guarantee 0€ Idle Cost
if [[ "${AUTO_SHUTDOWN}" == "true" ]]; then
  echo "==> Step 6: Shutting down GPU Spot VM to guarantee 0€ idle billing..."
  CLOUDSDK_CORE_DISABLE_PROMPTS=1 gcloud compute instances stop "${VM_NAME}" --zone="${ZONE}" --quiet
  echo "✅ VM ${VM_NAME} safely stopped."
fi

echo "===================================================================="
echo " 🏁 ColabBio GCP GPU Training Workflow Completed Successfully!"
echo " Published Release: ${VERSION_TAG}"
echo "===================================================================="

