#!/usr/bin/env bash
# ==============================================================================
# ColabBio Multi-Format VM & Offline Bundle Publisher
# Specification: CB-PLAN-PACKAGING-RELEASE-070 (Track 4)
#
# Usage:
#   ./publish-vm.sh --target s3 --bucket s3://colabbio-releases/v0.1.0 [--endpoint https://<r2>.r2.cloudflarestorage.com]
#   ./publish-vm.sh --target gcs --bucket gs://colabbio-releases/v0.1.0
#   ./publish-vm.sh --target gh-release --tag v0.1.0   # Only for artifacts < 2 GiB
# ==============================================================================
set -euo pipefail

DIST_DIR="${COLABBIO_VM_DIST_DIR:-$(cd "$(dirname "$0")/.." && pwd)/dist-vm}"
TARGET=""
BUCKET=""
ENDPOINT=""
TAG=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target) TARGET="${2:?}"; shift 2 ;;
    --bucket) BUCKET="${2:?}"; shift 2 ;;
    --endpoint) ENDPOINT="${2:?}"; shift 2 ;;
    --tag) TAG="${2:?}"; shift 2 ;;
    --dist-dir) DIST_DIR="${2:?}"; shift 2 ;;
    -h|--help)
      echo "Usage: $0 --target <s3|gcs|gh-release> [--bucket <uri>] [--endpoint <url>] [--tag <vX.Y.Z>]"
      exit 0
      ;;
    *) echo "Unknown argument: $1" >&2; exit 1 ;;
  esac
done

if [[ -z "$TARGET" || ! -d "$DIST_DIR" ]]; then
  echo "Error: --target is required and $DIST_DIR must exist." >&2
  exit 1
fi

case "$TARGET" in
  s3)
    [[ -n "$BUCKET" ]] || { echo "Error: --bucket required for s3 target" >&2; exit 1; }
    EXTRA=()
    [[ -n "$ENDPOINT" ]] && EXTRA+=(--endpoint-url "$ENDPOINT")
    aws s3 sync "$DIST_DIR" "$BUCKET" "${EXTRA[@]}"
    ;;
  gcs)
    [[ -n "$BUCKET" ]] || { echo "Error: --bucket required for gcs target" >&2; exit 1; }
    gcloud storage cp "$DIST_DIR/*" "$BUCKET/"
    ;;
  gh-release)
    [[ -n "$TAG" ]] || { echo "Error: --tag required for gh-release target" >&2; exit 1; }
    MAX_BYTES=$((2 * 1024 * 1024 * 1024))
    for f in "$DIST_DIR"/*; do
      [[ -f "$f" ]] || continue
      sz="$(stat -c%s "$f")"
      if (( sz >= MAX_BYTES )); then
        echo "Error: $f ($sz bytes) exceeds GitHub Releases 2 GiB per-file limit; use --target s3 or gcs." >&2
        exit 1
      fi
    done
    gh release upload "$TAG" "$DIST_DIR"/* --clobber
    ;;
  *)
    echo "Unsupported target: $TARGET (expected s3|gcs|gh-release)" >&2
    exit 1
    ;;
esac

echo "[publish-vm] Published artifacts from $DIST_DIR to $TARGET"
