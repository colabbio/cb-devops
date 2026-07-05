#!/usr/bin/env bash
# Orchestrates ColabBio E2E tests across environments (defaulting to Multipass)
set -e

VM_NAME="colabbio-test-node"

echo "========================================================="
echo " ColabBio E2E Matrix Runner (Multipass Isolated Environment) "
echo "========================================================="

# Check dependencies
if ! command -v multipass &> /dev/null; then
    echo "Error: multipass is not installed."
    exit 1
fi

echo "[1/4] Launching ephemeral Ubuntu VM: $VM_NAME..."
# 4 CPUs, 8GB RAM, 40GB disk minimum for K8s + Models
multipass launch jammy --name $VM_NAME --cpus 4 --memory 8G --disk 40G

echo "[2/4] Transferring repository code to VM..."
# Go to workspace root
cd ../../../
multipass transfer -r cb-devops $VM_NAME:/home/ubuntu/
multipass transfer -r cb-slidelab-abmil $VM_NAME:/home/ubuntu/
multipass transfer -r cb-nextflow-modules $VM_NAME:/home/ubuntu/
multipass transfer -r cb-vfs $VM_NAME:/home/ubuntu/

echo "[3/4] Provisioning ColabBio Node & Running Tests..."
# We run bats inside the VM
set +e
multipass exec $VM_NAME -- bash -c "
    echo '=> Patching Helm values to avoid ImagePullBackOffs...'
    sed -i 's|repository: colabbio/medvfs|repository: gcr.io/prevvy1/colabbio/medvfs|g' /home/ubuntu/cb-devops/cluster/charts/rwe-stack/values.yaml
    sed -i 's|tag: "24.5.3"|tag: "latest"|g' /home/ubuntu/cb-devops/cluster/charts/orthanc/values.yaml
    
    echo '=> Bootstrapping node with colabbio-node-init.sh'
    sudo bash /home/ubuntu/cb-devops/scripts/colabbio-node-init.sh --role master --chart-path /home/ubuntu/cb-devops/cluster/charts/rwe-stack
    
    echo '=> Installing Pytest testing framework'
    sudo apt-get update && sudo apt-get install -y python3-pytest
    
    echo '=> Executing E2E Test Suite'
    cd /home/ubuntu/cb-devops/tests/e2e
    sudo python3 -m pytest -v .
"
TEST_EXIT_CODE=$?
set -e

echo "[4/4] Tearing down ephemeral VM..."
multipass delete $VM_NAME
multipass purge

if [ $TEST_EXIT_CODE -eq 0 ]; then
    echo -e "\n✅ ALL TESTS PASSED SUCCESSFULLY."
else
    echo -e "\n❌ TESTS FAILED. See output above."
fi
exit $TEST_EXIT_CODE
