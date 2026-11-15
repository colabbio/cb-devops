#!/usr/bin/env bash
set -euo pipefail
# ==============================================================================
# simulate-sns-hierarchy.sh
# Deploys and tests SNS-PRAD-CRIB-2026 (N3 Hub -> N2 Regional -> N1 Full/Thin)
# on the local Kubernetes cluster using Skaffold + Helm cb-node.
# ==============================================================================

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

echo "🚀 [1/4] Syncing GCP SA secret & deploying 3-Tier Hierarchical Simulation via Skaffold..."
for ns in sns-hub-n3 sns-reg-gva-n2 sns-hosp-lafe-n1 sns-hosp-alcoy-n1; do
  kubectl create namespace "${ns}" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  if kubectl get secret colabbio-gcp-sa -n colabbio-dev >/dev/null 2>&1; then
    kubectl get secret colabbio-gcp-sa -n colabbio-dev -o json \
      | python3 -c "import json,sys; d=json.load(sys.stdin); d['metadata']={'name':d['metadata']['name'],'namespace':'${ns}'}; print(json.dumps(d))" \
      | kubectl apply -f - >/dev/null
  fi
done
cd "${ROOT_DIR}/cb-devops/k8s"
skaffold run -f skaffold-sns-sim.yaml --default-repo=localhost:32000 --status-check=false

echo "⏳ [2/4] Waiting for Hub (N3) and Hospital FHIR Proxy (N1) deployments..."
kubectl -n sns-hub-n3 rollout status deployment/cb-svc-ai-hub --timeout=120s
kubectl -n sns-reg-gva-n2 rollout status deployment/cb-svc-ai-reg --timeout=120s
kubectl -n sns-hosp-lafe-n1 rollout status deployment/cb-svc-fhir-proxy --timeout=120s
kubectl -n sns-hosp-alcoy-n1 rollout status deployment/cb-svc-fhir-proxy --timeout=120s

echo "🔌 [3/4] Opening temporary port-forwards..."
kubectl -n sns-hub-n3 port-forward svc/cb-svc-ai 18080:8080 >/tmp/pf-hub.log 2>&1 &
PF_HUB=$!
kubectl -n sns-hosp-lafe-n1 port-forward svc/cb-svc-fhir-proxy 18088:8088 >/tmp/pf-fhir.log 2>&1 &
PF_FHIR=$!
trap 'kill ${PF_HUB} ${PF_FHIR} 2>/dev/null || true' EXIT
echo "⏳ Waiting for HTTP endpoints on port-forward..."
for i in $(seq 1 30); do
  if curl -fsS http://localhost:18080/api/v1/nodes/topology >/dev/null 2>&1 && \
     curl -s -o /dev/null http://localhost:18088/fhir/Patient/TCGA-05-4244 2>/dev/null; then
    break
  fi
  sleep 2
done

echo "🧪 [4/4] Running End-to-End Hierarchical Study & Cohort ACL checks..."
echo "  -> Hub N3 Topology:"
curl -fsS http://localhost:18080/api/v1/nodes/topology | head -c 300; echo ""

echo "  -> Hub N3 Dispatching SNS-PRAD-CRIB-2026 to es-gva:"
curl -fsS -X POST http://localhost:18080/api/v1/studies/dispatch \
  -H "Content-Type: application/json" \
  -d '{"studyId":"sns-prad-crib-2026","targetGroup":"es-gva","strategy":"auto"}' | head -c 400; echo ""

echo "  -> N1 La Fe FHIR Proxy (In-Cohort Patient TCGA-05-4244 -> PHI Redacted):"
curl -fsS http://localhost:18088/fhir/Patient/TCGA-05-4244 \
  -H "X-ColabBio-Grant-Id: GRANT-2026-LAFE-001" | head -c 300; echo ""

echo "  -> N1 La Fe FHIR Proxy (Out-of-Cohort Patient PAT-OUTSIDE-999 -> Expected 403):"
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:18088/fhir/Patient/PAT-OUTSIDE-999 \
  -H "X-ColabBio-Grant-Id: GRANT-2026-LAFE-001")
echo "     HTTP Status = ${HTTP_CODE} (expected 403)"
[[ "${HTTP_CODE}" == "403" ]]

echo "✅ Simulation SNS-PRAD-CRIB-2026 passed all checks!"
