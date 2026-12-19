#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERIFY_SCRIPT="${SCRIPT_DIR}/../scripts/verify_federated_artifact_cosign.sh"
chmod +x "${VERIFY_SCRIPT}"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

ARTIFACT="${TMP_DIR}/adapter_delta.json"
echo '{"studyId":"study-prad-fed","l2Norm":1.0}' > "${ARTIFACT}"
SHA="$(sha256sum "${ARTIFACT}" | awk '{print $1}')"

"${VERIFY_SCRIPT}" "${ARTIFACT}" "${SHA}" "mlflow-run-001"

if "${VERIFY_SCRIPT}" "${ARTIFACT}" "0000000000000000000000000000000000000000000000000000000000000000" "mlflow-run-001" >/dev/null 2>&1; then
  echo "[FAIL] Expected tampered digest to be rejected"
  exit 1
fi

echo "[PASS] Negative check: tampered digest rejected"
