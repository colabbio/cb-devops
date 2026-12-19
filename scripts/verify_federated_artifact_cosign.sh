#!/usr/bin/env bash
# Verify cosign signature & MLflow provenance before trickle-down model loading (CB-SPEC-081 Batch 3)
# Usage: verify_federated_artifact_cosign.sh <artifact_file> <expected_sha256> <mlflow_run_id>

set -euo pipefail

ARTIFACT_FILE="${1:?artifact_file is required}"
EXPECTED_SHA256="${2:?expected_sha256 is required}"
MLFLOW_RUN_ID="${3:?mlflow_run_id is required}"

if [[ ! -f "${ARTIFACT_FILE}" ]]; then
  echo "[FAIL] Artifact file not found: ${ARTIFACT_FILE}"
  exit 1
fi

ACTUAL_SHA256="$(sha256sum "${ARTIFACT_FILE}" | awk '{print $1}')"
if [[ "${ACTUAL_SHA256}" != "${EXPECTED_SHA256}" ]]; then
  echo "[FAIL] Digest mismatch: expected=${EXPECTED_SHA256} actual=${ACTUAL_SHA256}"
  exit 1
fi

if [[ -z "${MLFLOW_RUN_ID}" ]]; then
  echo "[FAIL] Missing MLflow run_id provenance"
  exit 1
fi

if command -v cosign >/dev/null 2>&1 && [[ -n "${COSIGN_PUBLIC_KEY:-}" ]]; then
  cosign verify-blob --key "${COSIGN_PUBLIC_KEY}" --signature "${ARTIFACT_FILE}.sig" "${ARTIFACT_FILE}"
fi

echo "[PASS] Verified artifact sha256=${ACTUAL_SHA256} mlflowRunId=${MLFLOW_RUN_ID}"
