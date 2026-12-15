#!/usr/bin/env bash
# ==============================================================================
# ColabBio Zero-Clone Installer (https://get.colabbio.org)
# Specification: CB-SPEC-NODE-DEPLOY-069 & CB-PLAN-PACKAGING-RELEASE-070
#
# Usage:
#   curl -sSL https://get.colabbio.org | sh
#   curl -sSL https://get.colabbio.org | bash -s -- --solo
#   curl -sSL https://get.colabbio.org | bash -s -- --version v0.1.0 --bin-dir /usr/local/bin
# ==============================================================================
set -euo pipefail

VERSION="${COLABBIO_VERSION:-latest}"
BIN_DIR="${COLABBIO_BIN_DIR:-/usr/local/bin}"
MODE="cli"
START_SOLO="false"
RUN_REPORT="false"
WITH_MEDGEMMA_CPU="false"
VM_FORMAT=""
BASE_URL="${COLABBIO_DIST_URL:-https://github.com/colabbio}"
CLI_GCS_URL="${COLABBIO_CLI_GCS_URL:-https://storage.googleapis.com/colabbio-releases-public/cli}"
VM_BASE_URL="${COLABBIO_VM_BASE_URL:-https://storage.googleapis.com/colabbio-releases-public/vm}"
TMPDIR_CLEANUP=""
trap '[[ -n "${TMPDIR_CLEANUP:-}" ]] && rm -rf "$TMPDIR_CLEANUP"' EXIT

usage() {
  cat <<'EOF'
ColabBio Zero-Clone Installer

Options:
  --solo              Download docker-compose.solo.yml for a solo workstation (no K8s)
  --start             With --solo, immediately run 'docker compose -f docker-compose.solo.yml up -d'
  --with-medgemma-cpu Start local sovereign MedGemma 2 (medgemma2:e4b-q4) on CPU via Ollama (:11434/v1)
  --report            Run 'cb-node node report' after installation to verify services, sources & credentials
  --vm <format>       Download & verify pre-baked VM image (qcow2 | ova | vhdx)
  --version <tag>     Release tag to install (default: latest)
  --bin-dir <path>    Destination directory for CLI binaries (default: /usr/local/bin)
  -h, --help          Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --solo) MODE="solo"; shift ;;
    --start) START_SOLO="true"; shift ;;
    --with-medgemma-cpu) WITH_MEDGEMMA_CPU="true"; shift ;;
    --report) RUN_REPORT="true"; shift ;;
    --vm) MODE="vm"; VM_FORMAT="${2:?--vm requires qcow2|ova|vhdx}"; shift 2 ;;
    --version) VERSION="${2:?--version requires a value}"; shift 2 ;;
    --bin-dir) BIN_DIR="${2:?--bin-dir requires a value}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

detect_platform() {
  local os arch
  os="$(uname -s | tr '[:upper:]' '[:lower:]')"
  arch="$(uname -m)"
  case "$arch" in
    x86_64|amd64) arch="amd64" ;;
    aarch64|arm64) arch="arm64" ;;
    *) echo "Unsupported architecture: $arch" >&2; exit 1 ;;
  esac
  echo "${os}_${arch}"
}

download_file() {
  local url="$1" dest="$2"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL "$url" -o "$dest"
  elif command -v wget >/dev/null 2>&1; then
    wget -qO "$dest" "$url"
  else
    echo "Neither curl nor wget found." >&2
    exit 1
  fi
}

install_binary() {
  local repo="$1" bin_name="$2" platform="$3" tmpdir="$4"
  local url
  if [[ "$VERSION" == "latest" ]]; then
    url="${BASE_URL}/${repo}/releases/latest/download/${bin_name}_${platform}"
  else
    url="${BASE_URL}/${repo}/releases/download/${VERSION}/${bin_name}_${platform}"
  fi
  echo "[colabbio] Downloading ${bin_name} (${platform}, ${VERSION})..."
  if download_file "$url" "${tmpdir}/${bin_name}"; then
    chmod +x "${tmpdir}/${bin_name}"
    if [[ -w "$BIN_DIR" ]]; then
      mv "${tmpdir}/${bin_name}" "${BIN_DIR}/${bin_name}"
    else
      sudo install -m 0755 "${tmpdir}/${bin_name}" "${BIN_DIR}/${bin_name}"
    fi
    echo "[colabbio] Installed ${BIN_DIR}/${bin_name}"
  else
    echo "[colabbio] WARN: ${url} not yet published; skipping ${bin_name} binary." >&2
  fi
}

install_java_cli() {
  local tmpdir="$1" base_dl
  base_dl="${CLI_GCS_URL}/${VERSION}"
  echo "[colabbio] Downloading cb-node + cb-svc-cli.jar (${VERSION})..."
  if download_file "${base_dl}/cb-svc-cli.jar" "${tmpdir}/cb-svc-cli.jar" && \
     download_file "${base_dl}/cb-node" "${tmpdir}/cb-node"; then
    chmod +x "${tmpdir}/cb-node"
    if [[ -w "$BIN_DIR" ]]; then
      mv "${tmpdir}/cb-svc-cli.jar" "${BIN_DIR}/cb-svc-cli.jar"
      mv "${tmpdir}/cb-node" "${BIN_DIR}/cb-node"
    else
      sudo install -m 0644 "${tmpdir}/cb-svc-cli.jar" "${BIN_DIR}/cb-svc-cli.jar"
      sudo install -m 0755 "${tmpdir}/cb-node" "${BIN_DIR}/cb-node"
    fi
    echo "[colabbio] Installed ${BIN_DIR}/cb-node"
  else
    echo "[colabbio] WARN: ${base_dl}/cb-node not yet published; skipping cb-node." >&2
  fi
}

main() {
  local platform tmpdir
  platform="$(detect_platform)"
  tmpdir="$(mktemp -d)"
  TMPDIR_CLEANUP="$tmpdir"

  if [[ "$MODE" == "solo" ]]; then
    local compose_url="${COLABBIO_SOLO_COMPOSE_URL:-https://get.colabbio.org/docker-compose.solo.yml}"
    echo "[colabbio] Fetching docker-compose.solo.yml..."
    download_file "$compose_url" "docker-compose.solo.yml"
    echo "[colabbio] Saved ./docker-compose.solo.yml"
    if [[ "$START_SOLO" == "true" ]]; then
      if [[ "$WITH_MEDGEMMA_CPU" == "true" ]]; then
        docker compose -f docker-compose.solo.yml --profile medgemma-cpu up -d
        echo "[colabbio] Pulling MedGemma 2 E4B Q4 (CPU) in cb-solo-ollama-cpu..."
        docker exec cb-solo-ollama-cpu ollama pull medgemma2:e4b-q4 || echo "[colabbio] WARN: could not pull medgemma2:e4b-q4 automatically." >&2
      else
        docker compose -f docker-compose.solo.yml up -d
      fi
    else
      if [[ "$WITH_MEDGEMMA_CPU" == "true" ]]; then
        echo "[colabbio] Run: docker compose -f docker-compose.solo.yml --profile medgemma-cpu up -d"
      else
        echo "[colabbio] Run: docker compose -f docker-compose.solo.yml up -d"
      fi
    fi
    if [[ "$RUN_REPORT" == "true" ]] && command -v cb-node >/dev/null 2>&1; then
      cb-node node report --compose-file docker-compose.solo.yml
    fi
    exit 0
  fi

  if [[ "$MODE" == "vm" ]]; then
    case "$VM_FORMAT" in
      qcow2|ova|vhdx) ;;
      *) echo "Unsupported VM format: $VM_FORMAT (expected qcow2|ova|vhdx)" >&2; exit 1 ;;
    esac
    local vm_file="colabbio-edge-node.${VM_FORMAT}"
    local prefix="${VM_BASE_URL}/${VERSION}"
    echo "[colabbio] Downloading ${vm_file} and SHA256SUMS from ${prefix}..."
    download_file "${prefix}/${vm_file}" "${vm_file}"
    download_file "${prefix}/SHA256SUMS" "SHA256SUMS"
    grep " ${vm_file}\$" SHA256SUMS | sha256sum -c -
    if command -v cosign >/dev/null 2>&1 && download_file "${prefix}/SHA256SUMS.sig" "SHA256SUMS.sig" 2>/dev/null; then
      download_file "${prefix}/SHA256SUMS.pem" "SHA256SUMS.pem" 2>/dev/null || true
      cosign verify-blob --signature SHA256SUMS.sig --certificate SHA256SUMS.pem SHA256SUMS || true
    fi
    echo "[colabbio] Verified ${vm_file} ready for import."
    exit 0
  fi

  install_binary "cb-vfs" "medvfs" "$platform" "$tmpdir"
  install_java_cli "$tmpdir"
  if [[ "$RUN_REPORT" == "true" ]]; then
    "${BIN_DIR}/cb-node" node report || true
  fi
  echo "[colabbio] Done. Next: cb-node init --profile solo (or --profile hospital)"
}

main "$@"
