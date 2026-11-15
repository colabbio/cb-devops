#!/usr/bin/env bash
# ==============================================================================
# ColabBio DevOps — Progressive Chunked Cohort Pipeline Orchestrator
# ==============================================================================
# Progressively extracts histology embeddings in Spot-safe chunks (e.g. 50 cases)
# and performs a final consolidated MIL training on the full cohort.
#
# Usage:
#   ./run-cohort-pipeline-chunked.sh [OPTIONS]
#
# Options:
#   --chunk-size NUM        Patients per chunk (default: 50)
#   --total-cohort NUM      Total cohort target (default: 500)
#   --start-offset NUM      Initial offset (default: 0)
#   --study-spec FILE       Study manifest (default: cb-specs/catalog/pipelines/study.tcga-prad.yaml)
#   --vfs-spec FILE         MedVFS manifest (default: cb-specs/catalog/sources/tcga-prad-gcs-vfs.yaml)
#   --cohort-csv FILE       Full cohort CSV (default: cb-slidelab-abmil/conf/tcga_prad_cohort_500.csv)
#   --dry-run               Simulate execution without running cloud jobs
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

# Source .env if present
if [[ -f "${REPO_ROOT}/.env" ]]; then
  # shellcheck disable=SC1091
  source "${REPO_ROOT}/.env"
fi

CHUNK_SIZE=50
TOTAL_COHORT=500
START_OFFSET=0
STUDY_SPEC="cb-specs/catalog/pipelines/study.tcga-prad.yaml"
VFS_SPEC="cb-specs/catalog/sources/tcga-prad-gcs-vfs.yaml"
COHORT_CSV="cb-slidelab-abmil/conf/tcga_prad_cohort_500.csv"
DATA_LAKE_BUCKET="${COLABBIO_DATA_LAKE_BUCKET:-colabbio-data-lake-prevvy1}"
MAX_RETRIES=3
DRY_RUN=false

while [[ $# -gt 0 ]]; do
  case $1 in
    --chunk-size) CHUNK_SIZE="$2"; shift 2 ;;
    --total-cohort) TOTAL_COHORT="$2"; shift 2 ;;
    --start-offset) START_OFFSET="$2"; shift 2 ;;
    --study-spec) STUDY_SPEC="$2"; shift 2 ;;
    --vfs-spec) VFS_SPEC="$2"; shift 2 ;;
    --cohort-csv) COHORT_CSV="$2"; shift 2 ;;
    --max-retries) MAX_RETRIES="$2"; shift 2 ;;
    --dry-run) DRY_RUN=true; shift ;;
    -h|--help)
      grep '^#' "$0" | cut -c4-
      exit 0
      ;;
    *) echo "Unknown option: $1"; exit 1 ;;
  esac
done

TOTAL_CHUNKS=$(( (TOTAL_COHORT - START_OFFSET + CHUNK_SIZE - 1) / CHUNK_SIZE ))

echo "===================================================================="
echo " 🌐 ColabBio Progressive Chunked Cohort Orchestrator"
echo "===================================================================="
echo "  • Full Cohort:      ${COHORT_CSV} (${TOTAL_COHORT} patients)"
echo "  • Chunk Size:       ${CHUNK_SIZE} patients per Spot run"
echo "  • Total Chunks:     ${TOTAL_CHUNKS} chunks"
echo "  • Starting Offset:  ${START_OFFSET}"
echo "  • Study Manifest:   ${STUDY_SPEC}"
echo "  • Cloud Data Lake:  gs://${DATA_LAKE_BUCKET}/"
echo "===================================================================="

CURRENT_OFFSET=${START_OFFSET}
CHUNK_IDX=1

while [[ ${CURRENT_OFFSET} -lt ${TOTAL_COHORT} ]]; do
  REMAINING=$(( TOTAL_COHORT - CURRENT_OFFSET ))
  LIMIT=$(( REMAINING < CHUNK_SIZE ? REMAINING : CHUNK_SIZE ))
  END_PATIENT=$(( CURRENT_OFFSET + LIMIT ))
  
  echo ""
  echo "===================================================================="
  echo " ▶️ [CHUNK ${CHUNK_IDX}/${TOTAL_CHUNKS}] Offset: ${CURRENT_OFFSET} -> ${END_PATIENT} (${LIMIT} cases)"
  echo "===================================================================="
  
  DRY_RUN_FLAG=""
  if [[ "${DRY_RUN}" == "true" ]]; then
    DRY_RUN_FLAG="--dry-run"
  fi
  
  ATTEMPT=1
  SUCCESS=false
  
  while [[ ${ATTEMPT} -le ${MAX_RETRIES} ]]; do
    echo "--> Running chunk ${CHUNK_IDX} (Attempt ${ATTEMPT}/${MAX_RETRIES})..."
    
    if bash "${SCRIPT_DIR}/launch-gcp-training-job.sh" \
      --study-spec "${STUDY_SPEC}" \
      --vfs-spec "${VFS_SPEC}" \
      --cohort-csv "${COHORT_CSV}" \
      --cohort-offset "${CURRENT_OFFSET}" \
      --cohort-limit "${LIMIT}" \
      --version-tag "chunk-${CURRENT_OFFSET}-to-${END_PATIENT}" \
      --auto-shutdown \
      ${DRY_RUN_FLAG}; then
      
      echo "✅ Chunk ${CHUNK_IDX} completed and persistent features synced to Data Lake."
      SUCCESS=true
      break
    else
      EXIT_CODE=$?
      echo "⚠️ Chunk ${CHUNK_IDX} failed or preempted (Exit code: ${EXIT_CODE})."
      if [[ ${ATTEMPT} -lt ${MAX_RETRIES} ]]; then
        echo "⏳ Waiting 30 seconds before resuming chunk ${CHUNK_IDX} on Spot VM..."
        sleep 30
      fi
      ATTEMPT=$(( ATTEMPT + 1 ))
    fi
  done
  
  if [[ "${SUCCESS}" != "true" && "${DRY_RUN}" != "true" ]]; then
    echo "❌ Error: Chunk ${CHUNK_IDX} failed after ${MAX_RETRIES} attempts. Aborting."
    exit 1
  fi
  
  CURRENT_OFFSET=$(( CURRENT_OFFSET + LIMIT ))
  CHUNK_IDX=$(( CHUNK_IDX + 1 ))
done

echo ""
echo "===================================================================="
echo " 🏆 Phase 1 Complete: All ${TOTAL_COHORT} patient embeddings extracted!"
echo "===================================================================="
echo " Launching Phase 2: Consolidated Multi-Model Training (abMIL/TransMIL/CoxMIL)..."
echo " (Since all ${TOTAL_COHORT} features are cached in /data/features, training takes ~30s)"
echo "===================================================================="

FINAL_TAG="v$(date -u +"%Y%m%d_%H%M%SZ")-prad-${TOTAL_COHORT}-consolidated"

DRY_RUN_FLAG=""
if [[ "${DRY_RUN}" == "true" ]]; then
  DRY_RUN_FLAG="--dry-run"
fi

bash "${SCRIPT_DIR}/launch-gcp-training-job.sh" \
  --study-spec "${STUDY_SPEC}" \
  --vfs-spec "${VFS_SPEC}" \
  --cohort-csv "${COHORT_CSV}" \
  --version-tag "${FINAL_TAG}" \
  --auto-shutdown \
  ${DRY_RUN_FLAG}

echo ""
echo "===================================================================="
echo " 🏁 Progressive Cohort Pipeline Completed Successfully!"
echo " Published Final Production Release: ${FINAL_TAG}"
echo " GCS Models: gs://${DATA_LAKE_BUCKET}/models/releases/${FINAL_TAG}/"
echo " Triton Serving: gs://${DATA_LAKE_BUCKET}/triton_models/releases/${FINAL_TAG}/"
echo "===================================================================="
