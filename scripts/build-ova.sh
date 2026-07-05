#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# ColabBio OVA/QCOW2 Image Builder
# Orchestrates building the offline tarball and baking it into a VM image.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

echo "==> Step 1: Building Offline Bundle..."
cd "$(dirname "$0")"
./build-offline-bundle.sh

BUNDLE_FILE="colabbio-offline-bundle-v1.tar.gz"
if [[ ! -f "$BUNDLE_FILE" ]]; then
  echo "Error: Offline bundle not found at $BUNDLE_FILE"
  exit 1
fi

echo "==> Step 2: Validating Packer Template..."
cd ../packer
mkdir -p http
touch http/meta-data
cat <<EOF > http/user-data
#cloud-config
autoinstall:
  version: 1
  locale: en_US.UTF-8
  keyboard:
    layout: us
  identity:
    hostname: colabbio-edge
    username: ubuntu
    password: "\$6\$9Ro57T8AdiLur9l4\$jMpLEKcLO9Z/7TUgPplz/NZQK7PVv/v3noz85/xrkw28W4lbr18GY/UgI6sQl2se8hJMF3ak6XrrisftZkaJu."
  ssh:
    install-server: true
    allow-pw: true
  storage:
    layout:
      name: direct
  late-commands:
    - echo 'ubuntu ALL=(ALL) NOPASSWD:ALL' > /target/etc/sudoers.d/ubuntu
EOF

packer init colabbio-edge-node.pkr.hcl
packer validate colabbio-edge-node.pkr.hcl

echo "==> Step 3: Baking VM Image with Packer..."
echo "Note: This process will download the Ubuntu ISO and take 15-30 minutes."
# Uncomment the line below to actually run the build on CI
packer build -var "bundle_path=../scripts/${BUNDLE_FILE}" colabbio-edge-node.pkr.hcl

echo "==> Build process configured successfully!"
