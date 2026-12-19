#!/usr/bin/env bash
# Ephemeral Federated Job Teardown & Scratch Purge Hook (CB-SPEC-FEDERATED-ASYNC-JOBS-QUOTAS-080)
# Usage: federated_job_teardown.sh <study_id> <job_id> [scratch_base_dir]

set -euo pipefail

STUDY_ID="${1:?study_id is required}"
JOB_ID="${2:?job_id is required}"
SCRATCH_BASE="${3:-/var/colabbio/studies}"
RUNTIME="${COLABBIO_RUNTIME:-auto}"

JOB_SCRATCH_DIR="${SCRATCH_BASE}/${STUDY_ID}/jobs/${JOB_ID}"

echo "[teardown] Starting ephemeral teardown for study=${STUDY_ID} job=${JOB_ID}"

# 1. Terminate child containers / pods if runtime CLI is present
if [[ "${RUNTIME}" == "k8s" || ( "${RUNTIME}" == "auto" && -x "$(command -v kubectl || true)" ) ]]; then
  kubectl -n "${COLABBIO_NAMESPACE:-colabbio-edge}" delete pod -l "colabbio.org/federated-job-id=${JOB_ID}" \
    --grace-period=5 --ignore-not-found=true >/dev/null 2>&1 || true
fi

if [[ "${RUNTIME}" == "docker" || ( "${RUNTIME}" == "auto" && -x "$(command -v docker || true)" ) ]]; then
  CONTAINERS="$(docker ps -q --filter "label=colabbio.federated_job_id=${JOB_ID}" 2>/dev/null || true)"
  if [[ -n "${CONTAINERS}" ]]; then
    docker stop -t 5 ${CONTAINERS} >/dev/null 2>&1 || true
    docker rm -f ${CONTAINERS} >/dev/null 2>&1 || true
  fi
fi

# 2. Unmount any MedVFS FUSE/CSI mount under the job scratch dir
if [[ -d "${JOB_SCRATCH_DIR}/medvfs" ]] && command -v fusermount3 >/dev/null 2>&1; then
  fusermount3 -u "${JOB_SCRATCH_DIR}/medvfs" >/dev/null 2>&1 || true
fi

# 3. Purge local-scratch directory
if [[ -d "${JOB_SCRATCH_DIR}" ]]; then
  rm -rf "${JOB_SCRATCH_DIR}"
  echo "[teardown] Purged scratch directory: ${JOB_SCRATCH_DIR}"
else
  echo "[teardown] Scratch directory already clean: ${JOB_SCRATCH_DIR}"
fi

echo "[teardown] FEDERATED_JOB_TEARDOWN complete for job=${JOB_ID}"
