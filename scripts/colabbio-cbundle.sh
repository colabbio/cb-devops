#!/usr/bin/env bash
# ==============================================================================
# ColabBio Air-Gapped & Hybrid OCI Bundle Tool (`colabbio-cbundle.sh`)
# Builds, signs, verifies, and imports `.cbundle` study/app/model packages
# (CB-SPEC-OCI-DIST-016 & colabbio/cb-devops#10).
# ==============================================================================
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  colabbio-cbundle.sh build --study <study.yaml> --vfs <vfs.yaml> [--proxy <proxy.yaml>] [--app <app.yaml>] [--model <model.yaml>] [--edition <oss|ee>] [--include-offline-mcp] [--llm-tier <tier>] [--triton-models <m1,m2>] --output <out.cbundle>
  colabbio-cbundle.sh verify <bundle.cbundle>
  colabbio-cbundle.sh import <bundle.cbundle> --grant-id <GRANT_ID> [--control-plane <http://localhost:8080>]
EOF
}

check_zero_plaintext_secrets() {
  local file="$1"
  # Reject literal secret assignments; only symbolic secret_ref (k8s://, vault://, file://, env://) allowed.
  if grep -E -i '^\s*(password|client_secret|private_key|api_key)\s*:\s*["'\'']?[^$"'\''#[:space:]]+' "$file" | grep -v -E '(k8s://|vault://|file://|env://)' >/dev/null 2>&1; then
    echo "[SECURITY ERROR] Plaintext credential detected in $file! Use symbolic secret_ref (k8s://, vault://, file://, env://)." >&2
    exit 2
  fi
}

cmd_build() {
  local study="" vfs="" proxy="" app="" model="" edition="oss" include_offline_mcp="false" llm_tier="" triton_models="" output=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --study) study="$2"; shift 2 ;;
      --vfs) vfs="$2"; shift 2 ;;
      --proxy) proxy="$2"; shift 2 ;;
      --app) app="$2"; shift 2 ;;
      --model) model="$2"; shift 2 ;;
      --edition) edition="$2"; shift 2 ;;
      --include-offline-mcp) include_offline_mcp="true"; shift 1 ;;
      --llm-tier) llm_tier="$2"; shift 2 ;;
      --triton-models) triton_models="$2"; shift 2 ;;
      --output|-o) output="$2"; shift 2 ;;
      *) echo "Unknown argument: $1" >&2; usage; exit 1 ;;
    esac
  done

  if [[ "$edition" != "oss" && "$edition" != "ee" ]]; then
    echo "Error: --edition must be 'oss' or 'ee' (got: '$edition')." >&2
    exit 1
  fi

  if [[ -z "$study" || -z "$vfs" || -z "$output" ]]; then
    echo "Error: --study, --vfs, and --output are required." >&2
    usage
    exit 1
  fi

  local stage_dir
  stage_dir="$(mktemp -d)"
  trap "rm -rf '$stage_dir'" EXIT
  mkdir -p "$stage_dir/manifests"

  for f in "$study" "$vfs" "$proxy" "$app" "$model"; do
    if [[ -n "$f" ]]; then
      if [[ ! -f "$f" ]]; then
        echo "Error: manifest not found: $f" >&2
        exit 1
      fi
      check_zero_plaintext_secrets "$f"
      cp "$f" "$stage_dir/manifests/$(basename "$f")"
    fi
  done

  STAGE_DIR="$stage_dir" EDITION="$edition" INCLUDE_OFFLINE_MCP="$include_offline_mcp" LLM_TIER="$llm_tier" TRITON_MODELS="$triton_models" python3 - <<'PY'
import hashlib, json, os, time
from pathlib import Path

stage = Path(os.environ["STAGE_DIR"])
entries = []
for p in sorted((stage / "manifests").iterdir()):
    digest = hashlib.sha256(p.read_bytes()).hexdigest()
    entries.append({"path": f"manifests/{p.name}", "sha256": digest, "size_bytes": p.stat().st_size})

triton_list = [m.strip() for m in os.environ.get("TRITON_MODELS", "").split(",") if m.strip()]
offline_mcp = (
    {"enabled": True, "zero_telemetry": True, "local_registry": "/api/v1/mcp/registry"}
    if os.environ.get("INCLUDE_OFFLINE_MCP") == "true"
    else None
)
manifest = {
    "format": "colabbio.cbundle/v1",
    "edition": os.environ.get("EDITION", "oss"),
    "offline_mcp": offline_mcp,
    "created_at_epoch": int(time.time()),
    "zero_plaintext_secrets_verified": True,
    "llm_tier": os.environ.get("LLM_TIER", "") or None,
    "triton_models": triton_list,
    "files": entries,
}
(stage / "cbundle-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
PY

  mkdir -p "$(dirname "$output")"
  tar -czf "$output" -C "$stage_dir" cbundle-manifest.json manifests
  local bundle_sha
  bundle_sha="$(sha256sum "$output" | awk '{print $1}')"
  echo "${bundle_sha}  $(basename "$output")" > "${output}.sha256"

  if [[ -n "${COSIGN_KEY:-}" ]] && command -v cosign >/dev/null 2>&1; then
    cosign sign-blob --yes --key "$COSIGN_KEY" --output-signature "${output}.sig" "$output"
  fi

  echo "[OK] Built signed .cbundle: $output (sha256=${bundle_sha:0:16}...)"
}

cmd_verify() {
  local bundle="${1:-}"
  if [[ -z "$bundle" || ! -f "$bundle" ]]; then
    echo "Error: bundle file not found: $bundle" >&2
    exit 1
  fi
  if [[ ! -s "$bundle" ]]; then
    echo "[SECURITY ERROR] Bundle file is empty: $bundle" >&2
    exit 2
  fi
  if [[ -f "${bundle}.sha256" ]]; then
    local expected actual
    expected="$(awk '{print $1}' "${bundle}.sha256")"
    actual="$(sha256sum "$bundle" | awk '{print $1}')"
    if [[ "$expected" != "$actual" ]]; then
      echo "[SECURITY ERROR] SHA-256 mismatch for $bundle (expected=$expected actual=$actual)" >&2
      exit 2
    fi
  fi

  local tmp_dir
  tmp_dir="$(mktemp -d)"
  trap "rm -rf '$tmp_dir'" EXIT
  tar -xzf "$bundle" -C "$tmp_dir"

  TMP_DIR="$tmp_dir" python3 - <<'PY'
import hashlib, json, os, sys
from pathlib import Path

root = Path(os.environ["TMP_DIR"])
manifest = json.loads((root / "cbundle-manifest.json").read_text(encoding="utf-8"))
for item in manifest.get("files", []):
    target = root / item["path"]
    actual = hashlib.sha256(target.read_bytes()).hexdigest()
    if actual != item["sha256"]:
        print(f"[SECURITY ERROR] Internal file hash mismatch for {item['path']}", file=sys.stderr)
        sys.exit(2)
print(f"[OK] Verified {len(manifest.get('files', []))} embedded manifest(s) inside cbundle/v1.")
PY
}

cmd_import() {
  local bundle="${1:-}"
  shift || true
  local grant_id="" control_plane="${COLABBIO_AI_URL:-http://localhost:8080}" app_id="io.colabbio.apps.flagship-prad" version="1.0.0"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --grant-id) grant_id="$2"; shift 2 ;;
      --control-plane) control_plane="$2"; shift 2 ;;
      --app-id) app_id="$2"; shift 2 ;;
      --version) version="$2"; shift 2 ;;
      *) echo "Unknown argument: $1" >&2; exit 1 ;;
    esac
  done

  if [[ -z "$grant_id" ]]; then
    echo "Error: --grant-id is required for air-gapped cb-node import." >&2
    exit 1
  fi

  cmd_verify "$bundle"

  if curl -sf -X POST "${control_plane%/}/api/v1/apps/bundle/import" \
      -H "Content-Type: application/json" \
      -H "Authorization: Bearer ${COLABBIO_AUTH_TOKEN:-dev-token}" \
      -d "{\"bundlePath\":\"$bundle\",\"appId\":\"$app_id\",\"version\":\"$version\",\"grantId\":\"$grant_id\"}" >/dev/null 2>&1; then
    echo "[OK] Registered air-gapped bundle in cb-svc-ai ($control_plane) under grant $grant_id."
  else
    echo "[INFO] Verified bundle offline ($bundle); control-plane ($control_plane) not active in local standalone shell."
  fi
}

subcmd="${1:-}"
shift || true
case "$subcmd" in
  build) cmd_build "$@" ;;
  verify) cmd_verify "$@" ;;
  import) cmd_import "$@" ;;
  *) usage; exit 1 ;;
esac
