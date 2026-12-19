#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEARDOWN_SCRIPT="${SCRIPT_DIR}/../scripts/federated_job_teardown.sh"

chmod +x "${TEARDOWN_SCRIPT}"

TMP_SCRATCH="$(mktemp -d)"
trap 'rm -rf "${TMP_SCRATCH}"' EXIT

STUDY_ID="study-prad-2026"
JOB_ID="fjob-test-001"
JOB_DIR="${TMP_SCRATCH}/${STUDY_ID}/jobs/${JOB_ID}"

mkdir -p "${JOB_DIR}/medvfs"
echo "ephemeral-tensor" > "${JOB_DIR}/weights.pt"

COLABBIO_RUNTIME=none "${TEARDOWN_SCRIPT}" "${STUDY_ID}" "${JOB_ID}" "${TMP_SCRATCH}"

if [[ -d "${JOB_DIR}" ]]; then
  echo "[FAIL] Expected ${JOB_DIR} to be purged after teardown"
  exit 1
fi

echo "[PASS] Ephemeral federated job teardown purged ${JOB_DIR}"
