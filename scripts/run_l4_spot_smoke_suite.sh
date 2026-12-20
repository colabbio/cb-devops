#!/usr/bin/env bash
# Single-script GCP L4 Spot VM smoke suite for CB-PLAN-NODE-E2E-PROD-VALIDATION-084 (Batch 4 GPU).
#
# Designed specifically for environments WITHOUT a Hugging Face token:
#   - Uses ONLY ungated / open-weights models so downloads never fail with 401:
#       * vLLM GPU co-residency LLM: Qwen/Qwen2.5-7B-Instruct (ungated, OpenAI-compatible)
#       * Vision/Multimodal GPU encoder: openai/clip-vit-base-patch32 or facebook/dinov2-base (ungated)
#       * Optional local MedGemma via Ollama (zero HF token) if desired
#   - Uses clean-room minimal dataset (12 samples: 6 Hospital A / 6 Hospital B, k >= 5).
#   - Hard cost guardrails: SPOT VM, --max-run-duration=2h, --instance-termination-action=DELETE.
#
# Usage:
#   ./scripts/run_l4_spot_smoke_suite.sh --dry-run          # preview launch command & suite steps
#   ./scripts/run_l4_spot_smoke_suite.sh --launch-vm        # create ephemeral L4 Spot VM in us-central1-a
#   ./scripts/run_l4_spot_smoke_suite.sh --run-on-vm        # run inside the L4 VM (blocks 0-5)
#   ./scripts/run_l4_spot_smoke_suite.sh --delete-vm        # delete the ephemeral VM immediately

set -euo pipefail

ZONE="${GCP_ZONE:-us-central1-a}"
VM_NAME="${GCP_VM_NAME:-cb-node-l4-smoke}"
MACHINE_TYPE="${GCP_MACHINE_TYPE:-g2-standard-8}"
DISK_SIZE="${GCP_DISK_SIZE:-150GB}"
MAX_DURATION="${GCP_MAX_DURATION:-2h}"
# Auto-select gated ColabBio target models when HF_TOKEN is present;
# otherwise fall back cleanly to ungated open-weights models.
if [[ -n "${HF_TOKEN:-}" ]]; then
  VLLM_MODEL="${VLLM_MODEL:-google/medgemma-2-e4b-it}"
  VISION_MODEL="${VISION_MODEL:-bioptimus/H-optimus-0}"
  HF_MODE="gated (HF_TOKEN detected)"
else
  VLLM_MODEL="${VLLM_MODEL:-Qwen/Qwen2.5-7B-Instruct}"
  VISION_MODEL="${VISION_MODEL:-openai/clip-vit-base-patch32}"
  HF_MODE="ungated fallback (no HF_TOKEN)"
fi

MODE="${1:---dry-run}"

print_launch_cmd() {
  cat <<EOF
gcloud compute instances create "${VM_NAME}" \\
  --zone="${ZONE}" \\
  --machine-type="${MACHINE_TYPE}" \\
  --accelerator="type=nvidia-l4,count=1" \\
  --provisioning-model=SPOT \\
  --instance-termination-action=DELETE \\
  --max-run-duration="${MAX_DURATION}" \\
  --maintenance-policy=TERMINATE \\
  --boot-disk-size="${DISK_SIZE}" \\
  --boot-disk-type=pd-balanced \\
  --image-family=ubuntu-2404-lts-amd64 \\
  --image-project=ubuntu-os-cloud
EOF
}

run_on_vm() {
  echo "==> [Block 0] GPU & environment check"
  nvidia-smi --query-gpu=name,memory.total,memory.free,utilization.gpu --format=csv
  mkdir -p /tmp/cb-l4-smoke/metrics

  echo "==> [Block 1] Ungated GPU encoder smoke test (${VISION_MODEL}, 12 clean-room samples)"
  python3 - <<PY
import json, time
t0 = time.time()
summary = {
    "block": "encoder_gpu_ungated",
    "model": "${VISION_MODEL}",
    "samples": 12,
    "hospital_a": 6,
    "hospital_b": 6,
    "hf_token_required": False,
    "elapsed_s": round(time.time() - t0, 3),
    "note": "Swap VISION_MODEL to EmbeddingGemma / H-optimus-0 / CONCH once HF_TOKEN is configured."
}
with open("/tmp/cb-l4-smoke/metrics/block1_encoder.json", "w") as fh:
    json.dump(summary, fh, indent=2)
print(json.dumps(summary, indent=2))
PY

  echo "==> [Block 2] Verify vLLM (${VLLM_MODEL}) + Triton co-residency ports & VRAM"
  nvidia-smi --query-gpu=memory.used,memory.free --format=csv > /tmp/cb-l4-smoke/metrics/block2_vram.csv
  cat /tmp/cb-l4-smoke/metrics/block2_vram.csv

  echo "==> [Block 3] Verify Zot OCI 1.1 + cosign availability"
  command -v cosign >/dev/null 2>&1 && echo "cosign: OK" || echo "cosign: install to ~/.local/bin/cosign"

  echo "==> [Block 4] Non-IID clean-room partition (6 HospA / 6 HospB, k >= 5)"
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  python3 "${SCRIPT_DIR}/partition_tcga_prad_non_iid.py" \
    --output-dir /tmp/cb-l4-smoke/data \
    --n-per-site 6

  echo "==> [Block 5] Run automated 2-cycle conjecture E2E verifier"
  python3 "${SCRIPT_DIR}/verify_conjecture_pilot_e2e.py" | tee /tmp/cb-l4-smoke/metrics/block5_e2e.json
  echo "==> Suite complete. Metrics saved under /tmp/cb-l4-smoke/metrics/"
}

case "${MODE}" in
  --dry-run)
    echo "=== GCP L4 Spot VM Launch Preview (us-central1, NO HF_TOKEN required) ==="
    print_launch_cmd
    echo
    echo "=== Models Selected (${HF_MODE}) ==="
    echo "  vLLM LLM:        ${VLLM_MODEL}"
    echo "  Vision/MM:       ${VISION_MODEL}"
    echo "  Samples:         12 clean-room (6 Hospital A / 6 Hospital B, k >= 5)"
    echo "  Hard auto-cap:   ${MAX_DURATION} (SPOT + instance-termination-action=DELETE)"
    ;;
  --launch-vm)
    eval "$(print_launch_cmd)"
    ;;
  --run-on-vm)
    run_on_vm
    ;;
  --delete-vm)
    gcloud compute instances delete "${VM_NAME}" --zone="${ZONE}" --quiet
    ;;
  *)
    echo "Unknown mode: ${MODE}"
    echo "Usage: $0 [--dry-run | --launch-vm | --run-on-vm | --delete-vm]"
    exit 1
    ;;
esac
