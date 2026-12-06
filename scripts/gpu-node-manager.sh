#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# GPU Node Manager — Auto-start/stop GCP GPU node for Nextflow training jobs
#
# Usage:
#   ./gpu-node-manager.sh start    → Start VM, wait for K8s Ready
#   ./gpu-node-manager.sh stop     → Drain + stop VM
#   ./gpu-node-manager.sh status   → Check if node is Ready
#
# Called by Nextflow as pre/post-hook for TRAIN_MODEL process.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

VM_NAME="${GPU_VM_NAME:-colabbio-mini-vm}"
ZONE="${GPU_VM_ZONE:-europe-west1-b}"
KUBECTL="microk8s kubectl"
MAX_WAIT=300  # 5 minutes max wait for node readiness

log() { echo "[gpu-mgr] $(date +%H:%M:%S) $*"; }

case "${1:-}" in
  start)
    log "Starting GPU node '${VM_NAME}'..."

    # Check if already running
    STATE=$(gcloud compute instances describe "$VM_NAME" --zone="$ZONE" \
      --format="value(status)" 2>/dev/null || echo "NOT_FOUND")

    if [[ "$STATE" == "RUNNING" ]]; then
      log "VM already running."
    elif [[ "$STATE" == "TERMINATED" || "$STATE" == "STOPPED" ]]; then
      gcloud compute instances start "$VM_NAME" --zone="$ZONE" --quiet
      log "VM start command issued."
    else
      log "VM state: ${STATE}. Cannot start."
      exit 1
    fi

    # Wait for node to rejoin MicroK8s cluster
    log "Waiting for node to become Ready in K8s..."
    WAITED=0
    until $KUBECTL get node "$VM_NAME" 2>/dev/null | grep -q "Ready"; do
      if [[ $WAITED -ge $MAX_WAIT ]]; then
        log "ERROR: Node not ready after ${MAX_WAIT}s. Check MicroK8s join."
        exit 1
      fi
      sleep 10
      WAITED=$((WAITED + 10))
      log "  Waiting... (${WAITED}s / ${MAX_WAIT}s)"
    done

    log "GPU node '${VM_NAME}' is Ready. (${WAITED}s)"

    # Uncordon if previously drained
    $KUBECTL uncordon "$VM_NAME" 2>/dev/null || true
    ;;

  stop)
    log "Draining GPU node '${VM_NAME}'..."
    $KUBECTL drain "$VM_NAME" \
      --ignore-daemonsets \
      --delete-emptydir-data \
      --timeout=120s 2>/dev/null || true

    log "Stopping VM..."
    gcloud compute instances stop "$VM_NAME" --zone="$ZONE" --quiet
    log "GPU node stopped."
    ;;

  status)
    # K8s status
    if $KUBECTL get node "$VM_NAME" 2>/dev/null | grep -q "Ready"; then
      echo "K8S: Ready"
    else
      echo "K8S: NotReady"
    fi

    # GCP status
    STATE=$(gcloud compute instances describe "$VM_NAME" --zone="$ZONE" \
      --format="value(status)" 2>/dev/null || echo "NOT_FOUND")
    echo "GCP: ${STATE}"
    ;;

  enable-time-slicing)
    REPLICAS="${GPU_TIME_SLICING_REPLICAS:-4}"
    NS="${GPU_OPERATOR_NAMESPACE:-gpu-operator}"
    log "Applying NVIDIA GPU Time-Slicing (${REPLICAS}x replicas) ConfigMap in namespace '${NS}'..."
    cat <<YAML | $KUBECTL apply -n "$NS" -f -
apiVersion: v1
kind: ConfigMap
metadata:
  name: time-slicing-config
data:
  any: |-
    version: v1
    flags:
      migStrategy: none
    sharing:
      timeSlicing:
        resources:
          - name: nvidia.com/gpu
            replicas: ${REPLICAS}
YAML
    log "GPU Time-Slicing ConfigMap applied (${REPLICAS}x)."
    ;;

  *)
    echo "Usage: $0 {start|stop|status|enable-time-slicing}"
    echo ""
    echo "Environment variables:"
    echo "  GPU_VM_NAME   VM instance name (default: colabbio-mini-vm)"
    echo "  GPU_VM_ZONE   GCP zone (default: europe-west1-b)"
    exit 1
    ;;
esac
