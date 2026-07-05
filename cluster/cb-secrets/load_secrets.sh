#!/usr/bin/env bash
# Loads local secrets into the Kubernetes cluster for ColabBio
# Usage: ./load_secrets.sh [namespace]

set -e

NAMESPACE="${1:-colabbio-dev}"

echo "Creating colabbio-db-secrets in namespace ${NAMESPACE}..."
kubectl create secret generic colabbio-db-secrets \
  --namespace "${NAMESPACE}" \
  --from-literal=OMOP_POSTGRES_PASSWORD=admin \
  --from-literal=OMERO_POSTGRES_PASSWORD=admin \
  --dry-run=client -o yaml | kubectl apply -f -

echo "Configuring Google Cloud Artifact Registry access..."
  # In development, copy the long-lived gcr-json-key from the dev namespace to avoid token expiry
  if kubectl get secret gcr-json-key -n dev &>/dev/null; then
    echo "Copying gcr-json-key from dev namespace..."
    kubectl get secret gcr-json-key -n dev -o yaml | sed "s/namespace: dev/namespace: ${NAMESPACE}/" | kubectl apply -f -

    echo "Patching all ServiceAccounts in ${NAMESPACE} to use gcr-json-key..."
    for sa in $(kubectl get sa -n "${NAMESPACE}" -o jsonpath='{.items[*].metadata.name}'); do
      kubectl patch sa $sa -p '{"imagePullSecrets": [{"name": "gcr-json-key"}]}' -n "${NAMESPACE}"
    done
  else
    echo "WARNING: gcr-json-key not found in dev namespace. Skipping GCR secret creation."
  fi

echo "Secrets loaded successfully."
