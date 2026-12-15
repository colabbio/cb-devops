#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# ColabBio Zero-Kubernetes 3-Minute Bootstrap (Local Laptop & Rootless HPC/SLURM)
# Implements colabbio/cb-devops#7 (Refs colabbio/cb-docs#13)
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

MODE="local"
STUDY_FILE=""
WITH_MEDGEMMA=false
WORKSPACE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

usage() {
  cat <<EOF
Usage: colabbio init [--local | --hpc] [--with-medgemma] [--study <study.yaml>]

Options:
  --local          Zero-Kubernetes bootstrap for macOS/Linux laptops (uv + userspace MedVFS staging)
  --hpc            Rootless SLURM + Apptainer/Singularity bootstrap (MareNostrum 5 / NRP Nautilus)
  --llm-cpu        Configure local sovereign MedGemma 2 E4B on CPU (Ollama/LiteRT-LM on localhost:11434/v1)
  --with-medgemma  Alias for --llm-cpu
  --study <path>   Optional study.yaml manifest to validate against cb-specs schema
  -h, --help       Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --local) MODE="local"; shift ;;
    --hpc)   MODE="hpc"; shift ;;
    --llm-cpu|--with-medgemma) WITH_MEDGEMMA=true; shift ;;
    --study) STUDY_FILE="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

echo "=== ColabBio 3-Minute Zero-K8s Bootstrap (mode=${MODE}) ==="

# 1. Ensure uv is available for deterministic Python environments
if ! command -v uv >/dev/null 2>&1; then
  echo "[1/4] Installing uv Python package manager..."
  curl -LsSf https://astral.sh/uv/install.sh | sh
  export PATH="$HOME/.local/bin:$PATH"
else
  echo "[1/4] uv detected: $(command -v uv)"
fi

# 2. Sync locked Python environment in WSI_MIL if present
if [[ -f "${WORKSPACE_ROOT}/WSI_MIL/pyproject.toml" ]]; then
  echo "[2/4] Syncing deterministic WSI_MIL Python environment via uv..."
  (cd "${WORKSPACE_ROOT}/WSI_MIL" && uv sync --frozen --no-install-project || uv sync --no-install-project)
else
  echo "[2/4] WSI_MIL/pyproject.toml not found; skipping Python sync."
fi

# 3. Prepare userspace MedVFS mount/staging directory (no root /dev/fuse required in HPC)
MEDVFS_DIR="${COLABBIO_MEDVFS_DIR:-$HOME/.colabbio/medvfs}"
mkdir -p "${MEDVFS_DIR}/cohorts" "${MEDVFS_DIR}/cache"
echo "[3/4] Userspace MedVFS staging directory ready at ${MEDVFS_DIR}"

if command -v medvfs >/dev/null 2>&1; then
  echo "[3a/4] Running MedVFS Doctor host pre-flight & NVMe cache microbenchmark..."
  medvfs doctor --host-only --probe-io --cache-dir "${MEDVFS_DIR}/cache" || {
    echo "⚠ medvfs doctor reported pre-flight issues (review remediation hints above)." >&2
  }
else
  echo "[3a/4] 'medvfs' binary not found in \$PATH; skipping 'medvfs doctor --host-only --probe-io'."
fi

if [[ "$MODE" == "hpc" ]]; then
  SLURM_TEMPLATE="${MEDVFS_DIR}/colabbio_slurm_apptainer.sbatch"
  cat > "${SLURM_TEMPLATE}" <<'SBATCH'
#!/usr/bin/env bash
#SBATCH --job-name=colabbio-study
#SBATCH --cpus-per-task=16
#SBATCH --mem=64G
#SBATCH --gres=gpu:1
#SBATCH --time=04:00:00

export NXF_OFFLINE=true
export NXF_APPTAINER_CACHEDIR="${COLABBIO_APPTAINER_CACHE:-$HOME/.colabbio/apptainer_cache}"
mkdir -p "$NXF_APPTAINER_CACHEDIR"

nextflow run "${COLABBIO_ORCHESTRATOR:-orchestrator.nf}" \
  -profile apptainer \
  --config "${1:-study.yaml}"
SBATCH
  chmod +x "${SLURM_TEMPLATE}"
  echo "[3b/4] Generated rootless SLURM + Apptainer template: ${SLURM_TEMPLATE}"
fi

if [[ "$WITH_MEDGEMMA" == "true" ]]; then
  MEDGEMMA_ENV="${MEDVFS_DIR}/medgemma_local.env"
  cat > "${MEDGEMMA_ENV}" <<'ENV'
COLABBIO_LLM_PROFILE=local-cpu
colabbio.llm.provider=openai-compatible-edge
colabbio.llm.base-url=http://localhost:11434/v1
llm_model=medgemma2:e4b-q4
ENV
  echo "[3c/4] Wrote sovereign local MedGemma 2 E4B profile: ${MEDGEMMA_ENV}"
  if command -v ollama >/dev/null 2>&1; then
    echo "[3c/4] Ollama detected; pulling medgemma2:e4b-q4..."
    ollama pull medgemma2:e4b-q4 || echo "⚠ Could not pull medgemma2:e4b-q4 offline; load GGUF manually." >&2
  else
    echo "[3c/4] Ollama not found in \$PATH; install Ollama or llama.cpp and serve medgemma2:e4b-q4 on :11434/v1."
  fi
fi

# 4. Optional study.yaml schema validation
if [[ -n "$STUDY_FILE" ]]; then
  SCHEMA_FILE="${WORKSPACE_ROOT}/cb-specs/schemas/study.v1.1.schema.json"
  if [[ -f "$STUDY_FILE" && -f "$SCHEMA_FILE" ]]; then
    echo "[4/4] Validating ${STUDY_FILE} against study.v1.1.schema.json..."
    python3 -c "
import json, sys, yaml
with open('${SCHEMA_FILE}') as sf: schema = json.load(sf)
with open('${STUDY_FILE}') as yf: data = yaml.safe_load(yf)
try:
    import jsonschema
    jsonschema.validate(instance=data, schema=schema)
    print('✓ study.yaml is schema-valid')
except ImportError:
    assert 'version' in data and 'metadata' in data
    print('✓ study.yaml basic structural check passed')
"
  else
    echo "[4/4] Study or schema file not found (${STUDY_FILE}); skipping validation."
  fi
else
  echo "[4/4] Ready. Run 'colabbio study run <study.yaml>' or 'sbatch ${MEDVFS_DIR}/colabbio_slurm_apptainer.sbatch <study.yaml>'."
fi
