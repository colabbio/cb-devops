#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# ColabBio Offline Bundle Builder
# Creates an air-gapped installation tarball containing MicroK8s, Docker images,
# Helm charts, and the init script.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

BUNDLE_NAME="colabbio-offline-bundle-v1"
BUNDLE_DIR="/tmp/$BUNDLE_NAME"
OUTPUT_DIR="$(pwd)"

echo "==> Preparing bundle directory at $BUNDLE_DIR"
rm -rf "$BUNDLE_DIR"
mkdir -p "$BUNDLE_DIR"/{images,snap,charts}

# 1. Download MicroK8s Snaps
echo "==> Downloading MicroK8s snap (1.30/stable)..."
pushd "$BUNDLE_DIR/snap" > /dev/null
snap download microk8s --channel=1.30/stable
popd > /dev/null

# 2. Package Helm Charts
echo "==> Packaging Helm charts..."
pushd ../cluster/charts/rwe-stack > /dev/null
helm dependency update
popd > /dev/null

cp -r ../cluster/charts/rwe-stack "$BUNDLE_DIR/charts/"
helm repo add cnpg https://cloudnative-pg.github.io/charts 2>/dev/null || true
helm repo update
helm pull cnpg/cloudnative-pg --destination "$BUNDLE_DIR/charts/"

# 3. Parse and Pull Docker Images
echo "==> Parsing required Docker images..."
declare -a IMAGES=(
  # Base requirements for MicroK8s addons (hostpath, dns) usually come pre-bundled in the snap,
  # but CNPG explicitly needs these:
  "ghcr.io/cloudnative-pg/postgresql:16"
  "ghcr.io/cloudnative-pg/cloudnative-pg:1.23.1"
)

# Extract images from rwe-stack templates
HELM_IMAGES=$(helm template colabbio ../cluster/charts/rwe-stack | awk '/image: / {print $2}' | tr -d '"'\''')
for img in $HELM_IMAGES; do
  IMAGES+=("$img")
done

# Remove duplicates
IMAGES=($(echo "${IMAGES[@]}" | tr ' ' '\n' | sort -u | tr '\n' ' '))

echo "==> Pulling ${#IMAGES[@]} images..."
for img in "${IMAGES[@]}"; do
  echo "  -> Pulling $img"
  docker pull "$img" || echo "Warning: Failed to pull $img. Assuming it exists locally."
done

echo "==> Exporting images to tarball..."
VALID_IMAGES=()
for img in "${IMAGES[@]}"; do
  if docker image inspect "$img" >/dev/null 2>&1; then
    VALID_IMAGES+=("$img")
  else
    echo "Warning: Image $img not found locally, skipping export."
  fi
done

if [ ${#VALID_IMAGES[@]} -eq 0 ]; then
  echo "Error: No valid images to export!"
  exit 1
fi

docker save -o "$BUNDLE_DIR/images/colabbio-images.tar" "${VALID_IMAGES[@]}"

# 4. Copy scripts and docs
echo "==> Copying installation scripts..."
cp colabbio-node-init.sh "$BUNDLE_DIR/"
chmod +x "$BUNDLE_DIR/colabbio-node-init.sh"
# Copy IT Guide if exists
if [[ -f "../../cb-docs/business/Hospital_IT_Offline_Install_Guide.md" ]]; then
  cp "../../cb-docs/business/Hospital_IT_Offline_Install_Guide.md" "$BUNDLE_DIR/README.md"
else
  echo "Please read the documentation for offline installation instructions." > "$BUNDLE_DIR/README.txt"
fi

# 5. Compress
echo "==> Compressing bundle..."
tar -czf "${OUTPUT_DIR}/${BUNDLE_NAME}.tar.gz" -C /tmp "$BUNDLE_NAME"

# Cleanup
rm -rf "$BUNDLE_DIR"

echo "==> SUCCESS! Offline bundle created at ${OUTPUT_DIR}/${BUNDLE_NAME}.tar.gz"
