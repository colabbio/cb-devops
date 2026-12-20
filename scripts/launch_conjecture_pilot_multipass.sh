#!/usr/bin/env bash
# 3-VM Multipass promotion script for CB-PLAN-MULTI-LEVEL-CONJECTURE-PILOT-074 (Batch 4)
# Launches:
#   - cb-vm-central (4 vCPU, 8 GB RAM): Literature MCP + Central Coordinator
#   - cb-vm-hosp-a  (4 vCPU, 8 GB RAM): Edge Agent A + Hospital A Non-IID MedVFS partition
#   - cb-vm-hosp-b  (4 vCPU, 8 GB RAM): Edge Agent B + Hospital B Non-IID MedVFS partition
#
# Usage:
#   ./scripts/launch_conjecture_pilot_multipass.sh [--dry-run]

set -euo pipefail

DRY_RUN=false
if [[ "${1:-}" == "--dry-run" ]]; then
  DRY_RUN=true
fi

VMS=("cb-vm-central" "cb-vm-hosp-a" "cb-vm-hosp-b")
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
DATA_DIR="${REPO_ROOT}/local/pilot-074-data"

run_cmd() {
  if [[ "${DRY_RUN}" == "true" ]]; then
    echo "[DRY-RUN] $*"
  else
    "$@"
  fi
}

echo "==> Generating Non-IID TCGA-PRAD TSS partitions in ${DATA_DIR}"
run_cmd python3 "${SCRIPT_DIR}/partition_tcga_prad_non_iid.py" --output-dir "${DATA_DIR}"

for vm in "${VMS[@]}"; do
  echo "==> Provisioning Multipass VM: ${vm}"
  run_cmd multipass launch 24.04 --name "${vm}" --cpus 4 --memory 8G --disk 20G
done

echo "==> Transferring isolated partitions and stateless agent scripts"
run_cmd multipass transfer "${REPO_ROOT}/docker/mcp-literature/server.py" "cb-vm-central:/tmp/mcp_literature.py"
run_cmd multipass transfer "${REPO_ROOT}/docker/cb-edge-conjecture-agent/agent.py" "cb-vm-hosp-a:/tmp/edge_agent.py"
run_cmd multipass transfer "${REPO_ROOT}/docker/cb-edge-conjecture-agent/agent.py" "cb-vm-hosp-b:/tmp/edge_agent.py"
run_cmd multipass transfer -r "${DATA_DIR}/hospital-a" "cb-vm-hosp-a:/tmp/medvfs-a"
run_cmd multipass transfer -r "${DATA_DIR}/hospital-b" "cb-vm-hosp-b:/tmp/medvfs-b"

echo "==> Starting services (read-only mount semantics enforced)"
run_cmd multipass exec cb-vm-central -- bash -c "nohup env PORT=8095 EGRESS_ENABLED=false python3 /tmp/mcp_literature.py >/tmp/mcp.log 2>&1 &"
run_cmd multipass exec cb-vm-hosp-a -- bash -c "nohup env PORT=8090 HOSPITAL_ID=hospital-a MEDVFS_DATA_DIR=/tmp/medvfs-a MIN_COHORT_K=5 python3 /tmp/edge_agent.py >/tmp/edge.log 2>&1 &"
run_cmd multipass exec cb-vm-hosp-b -- bash -c "nohup env PORT=8090 HOSPITAL_ID=hospital-b MEDVFS_DATA_DIR=/tmp/medvfs-b MIN_COHORT_K=5 python3 /tmp/edge_agent.py >/tmp/edge.log 2>&1 &"

echo "==> Multipass 3-VM pilot topology ready."
echo "    Note: verify iptables/ufw or WireGuard ACL blocks cb-vm-hosp-a <-> cb-vm-hosp-b traffic."
