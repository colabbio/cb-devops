#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# ColabBio Multi-Format VM Builder (QCOW2, OVA, VHDX)
# Orchestrates building the offline tarball, baking QCOW2 with Packer,
# converting to OVA (VMDK+OVF) and VHDX, and generating SHA256 + cosign.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

FORMATS="${COLABBIO_VM_FORMATS:-qcow2,ova,vhdx}"
SKIP_PACKER="${SKIP_PACKER:-false}"

echo "==> Step 1: Building Offline Bundle..."
cd "$(dirname "$0")"
if [[ "$SKIP_PACKER" != "true" ]]; then
  ./build-offline-bundle.sh
fi

BUNDLE_FILE="colabbio-offline-bundle-v1.tar.gz"
if [[ "$SKIP_PACKER" != "true" && ! -f "$BUNDLE_FILE" ]]; then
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

if [[ "$SKIP_PACKER" != "true" ]]; then
  packer init colabbio-edge-node.pkr.hcl
  packer validate colabbio-edge-node.pkr.hcl

  echo "==> Step 3: Baking VM Image with Packer..."
  echo "Note: This process will download the Ubuntu ISO and take 15-30 minutes."
  packer build -var "bundle_path=../scripts/${BUNDLE_FILE}" colabbio-edge-node.pkr.hcl
fi

QCOW2_SRC="output-colabbio/colabbio-edge-node.qcow2"
DIST_DIR="../dist-vm"
mkdir -p "$DIST_DIR"

if [[ -f "$QCOW2_SRC" ]]; then
  if [[ ",$FORMATS," == *",qcow2,"* ]]; then
    cp -f "$QCOW2_SRC" "$DIST_DIR/colabbio-edge-node.qcow2"
  fi
  if [[ ",$FORMATS," == *",vhdx,"* ]] && command -v qemu-img >/dev/null 2>&1; then
    echo "==> Converting QCOW2 -> VHDX..."
    qemu-img convert -p -f qcow2 -O vhdx "$QCOW2_SRC" "$DIST_DIR/colabbio-edge-node.vhdx"
  fi
  if [[ ",$FORMATS," == *",ova,"* ]] && command -v qemu-img >/dev/null 2>&1; then
    echo "==> Converting QCOW2 -> OVA (VMDK + OVF)..."
    OVF_TMP="$(mktemp -d)"
    qemu-img convert -p -f qcow2 -O vmdk -o subformat=streamOptimized "$QCOW2_SRC" "$OVF_TMP/colabbio-edge-node-disk1.vmdk"
    VMDK_SIZE="$(stat -c%s "$OVF_TMP/colabbio-edge-node-disk1.vmdk")"
    cat <<OVFEOF > "$OVF_TMP/colabbio-edge-node.ovf"
<?xml version="1.0" encoding="UTF-8"?>
<Envelope xmlns="http://schemas.dmtf.org/ovf/envelope/1" xmlns:ovf="http://schemas.dmtf.org/ovf/envelope/1" xmlns:rasd="http://schemas.dmtf.org/wbem/wscim/1/cim-schema/2/CIM_ResourceAllocationSettingData" xmlns:vssd="http://schemas.dmtf.org/wbem/wscim/1/cim-schema/2/CIM_VirtualSystemSettingData">
  <References><File ovf:href="colabbio-edge-node-disk1.vmdk" ovf:id="file1" ovf:size="${VMDK_SIZE}"/></References>
  <DiskSection><Info>Virtual disk</Info><Disk ovf:capacity="50" ovf:capacityAllocationUnits="byte * 2^30" ovf:diskId="vmdisk1" ovf:fileRef="file1" ovf:format="http://www.vmware.com/interfaces/specifications/vmdk.html#streamOptimized"/></DiskSection>
  <VirtualSystem ovf:id="colabbio-edge-node">
    <Info>ColabBio Sovereign Edge Node</Info>
    <Name>colabbio-edge-node</Name>
    <VirtualHardwareSection>
      <Info>Virtual hardware</Info>
      <System><vssd:ElementName>Virtual Hardware Family</vssd:ElementName><vssd:InstanceID>0</vssd:InstanceID><vssd:VirtualSystemIdentifier>colabbio-edge-node</vssd:VirtualSystemIdentifier><vssd:VirtualSystemType>vmx-14</vssd:VirtualSystemType></System>
      <Item><rasd:Description>Number of Virtual CPUs</rasd:Description><rasd:ElementName>8 virtual CPU(s)</rasd:ElementName><rasd:InstanceID>1</rasd:InstanceID><rasd:ResourceType>3</rasd:ResourceType><rasd:VirtualQuantity>8</rasd:VirtualQuantity></Item>
      <Item><rasd:AllocationUnits>byte * 2^20</rasd:AllocationUnits><rasd:Description>Memory Size</rasd:Description><rasd:ElementName>16384MB of memory</rasd:ElementName><rasd:InstanceID>2</rasd:InstanceID><rasd:ResourceType>4</rasd:ResourceType><rasd:VirtualQuantity>16384</rasd:VirtualQuantity></Item>
      <Item><rasd:ElementName>Hard Disk 1</rasd:ElementName><rasd:HostResource>ovf:/disk/vmdisk1</rasd:HostResource><rasd:InstanceID>3</rasd:InstanceID><rasd:ResourceType>17</rasd:ResourceType></Item>
    </VirtualHardwareSection>
  </VirtualSystem>
</Envelope>
OVFEOF
    tar -C "$OVF_TMP" -cf "$DIST_DIR/colabbio-edge-node.ova" colabbio-edge-node.ovf colabbio-edge-node-disk1.vmdk
    rm -rf "$OVF_TMP"
  fi
  (cd "$DIST_DIR" && sha256sum colabbio-edge-node.* > SHA256SUMS)
  if command -v cosign >/dev/null 2>&1 && [[ -f "$DIST_DIR/SHA256SUMS" ]]; then
    cosign sign-blob --yes --output-signature "$DIST_DIR/SHA256SUMS.sig" --output-certificate "$DIST_DIR/SHA256SUMS.pem" "$DIST_DIR/SHA256SUMS" || true
  fi
  echo "==> VM artifacts ready in $DIST_DIR"
else
  echo "==> Note: $QCOW2_SRC not present (run packer build to generate)."
fi
