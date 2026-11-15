#!/usr/bin/env bash
set -e
SECRETS_FILE="$(dirname "$0")/../.secrets/ghcr.env"
if [ -f "$SECRETS_FILE" ]; then
    source "$SECRETS_FILE"
else
    echo "Secrets file not found at $SECRETS_FILE"
    exit 1
fi

NAMESPACE="${1:-colabbio-dev}"
echo "Creating/Updating ghcr-secret in namespace $NAMESPACE..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -
kubectl create secret docker-registry ghcr-secret \
    --docker-server="${GHCR_REGISTRY}" \
    --docker-username="${GHCR_USERNAME}" \
    --docker-password="${GHCR_TOKEN}" \
    --namespace="${NAMESPACE}" \
    --dry-run=client -o yaml | kubectl apply -f -
echo "✅ ghcr-secret successfully configured in $NAMESPACE."
