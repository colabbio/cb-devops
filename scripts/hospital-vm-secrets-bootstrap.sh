#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# ColabBio Hospital VM Credential Bootstrap Utility (CB-SPEC-CRED-022 & CB-GUIDE-HOSPITAL-VM-CRED-001)
# ==============================================================================
# Provisions the multikey SecretBundle structure required by Clinical Data Proxies
# (cb-svc-fhir-proxy, Orthanc VNA Bridge, Nginx OMERO Gateway, PostgreSQL FDW+RLS)
# and MedVFS (cb-vfs) inside a Hospital Virtual Machine.
#
# Supported modes:
#   --mode k8s  : Creates Kubernetes Secrets in K3s / RKE2 / MicroK8s (k8s://...)
#   --mode file : Creates chmod 0600 secret directories under /etc/colabbio/secrets (file://...)
# ==============================================================================

MODE="file"
NAMESPACE="colabbio-edge"
TENANT="hospital-lafe"
SECRETS_ROOT="/etc/colabbio/secrets"
DRY_RUN="false"

usage() {
    cat <<EOF
Usage: $0 [options]

Options:
  --mode <k8s|file>       Secret storage backend on the Hospital VM (default: file)
  --namespace <ns>        Kubernetes namespace when --mode=k8s (default: colabbio-edge)
  --tenant <tenant-id>    Hospital tenant identifier (default: hospital-lafe)
  --secrets-root <dir>    Host root directory when --mode=file (default: /etc/colabbio/secrets)
  --dry-run               Print actions without writing secrets
  -h, --help              Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --mode) MODE="$2"; shift 2 ;;
        --namespace) NAMESPACE="$2"; shift 2 ;;
        --tenant) TENANT="$2"; shift 2 ;;
        --secrets-root) SECRETS_ROOT="$2"; shift 2 ;;
        --dry-run) DRY_RUN="true"; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown argument: $1" >&2; usage; exit 1 ;;
    esac
done

FHIR_CLIENT_ID="${HOSPITAL_FHIR_CLIENT_ID:-colabbio-edge-${TENANT}}"
VNA_CLIENT_ID="${HOSPITAL_VNA_CLIENT_ID:-colabbio-vna-bridge-${TENANT}}"
VNA_CLIENT_SECRET="${HOSPITAL_VNA_CLIENT_SECRET:-CHANGE_ME_VNA_OAUTH_SECRET}"
OMERO_RW_USER="${HOSPITAL_OMERO_RW_USER:-svc_colabbio_rw}"
OMERO_RW_PASS="${HOSPITAL_OMERO_RW_PASS:-CHANGE_ME_OMERO_RW_PASS}"
OMERO_RO_USER="${HOSPITAL_OMERO_RO_USER:-svc_colabbio_ro}"
OMERO_RO_PASS="${HOSPITAL_OMERO_RO_PASS:-CHANGE_ME_OMERO_RO_PASS}"
OMOP_RO_USER="${HOSPITAL_OMOP_RO_USER:-omop_cdm_readonly}"
OMOP_RO_PASS="${HOSPITAL_OMOP_RO_PASS:-CHANGE_ME_OMOP_RO_PASS}"

echo "================================================================================"
echo "[ColabBio Hospital VM Secrets Bootstrap] Mode='${MODE}' Tenant='${TENANT}'"
echo "Specification: CB-SPEC-CRED-022 (Zero-Credential Footprint in Compute Workloads)"
echo "================================================================================"

if [[ "${MODE}" == "file" ]]; then
    if [[ "${DRY_RUN}" == "true" ]]; then
        echo "[DRY-RUN] Would create chmod 0700 directories under ${SECRETS_ROOT}/{hospital-fhir,hospital-vna,hospital-omero,hospital-omop}"
        exit 0
    fi

    mkdir -p "${SECRETS_ROOT}/hospital-fhir" \
             "${SECRETS_ROOT}/hospital-vna" \
             "${SECRETS_ROOT}/hospital-omero" \
             "${SECRETS_ROOT}/hospital-omop"
    chmod 0700 "${SECRETS_ROOT}" "${SECRETS_ROOT}"/hospital-*

    # 1. FHIR HIS SecretBundle
    printf "%s" "${FHIR_CLIENT_ID}" > "${SECRETS_ROOT}/hospital-fhir/client_id"
    [[ -f "${SECRETS_ROOT}/hospital-fhir/private_key.pem" ]] || printf "# Paste SMART Backend Services RS384 PKCS#8 private key here\n" > "${SECRETS_ROOT}/hospital-fhir/private_key.pem"
    [[ -f "${SECRETS_ROOT}/hospital-fhir/tls.crt" ]] || printf "# Paste Hospital mTLS Client Certificate PEM here\n" > "${SECRETS_ROOT}/hospital-fhir/tls.crt"
    [[ -f "${SECRETS_ROOT}/hospital-fhir/tls.key" ]] || printf "# Paste Hospital mTLS Client Private Key PEM here\n" > "${SECRETS_ROOT}/hospital-fhir/tls.key"
    [[ -f "${SECRETS_ROOT}/hospital-fhir/ca.crt" ]]  || printf "# Paste Hospital Root CA PEM here\n" > "${SECRETS_ROOT}/hospital-fhir/ca.crt"

    # 2. DICOM / VNA SecretBundle
    cat <<EOF > "${SECRETS_ROOT}/hospital-vna/credentials.json"
{
  "client_id": "${VNA_CLIENT_ID}",
  "client_secret": "${VNA_CLIENT_SECRET}"
}
EOF

    # 3. OMERO Role-Mapped Service Account SecretBundle (RW + RO)
    cat <<EOF > "${SECRETS_ROOT}/hospital-omero/credentials.json"
{
  "rw_username": "${OMERO_RW_USER}",
  "rw_password": "${OMERO_RW_PASS}",
  "ro_username": "${OMERO_RO_USER}",
  "ro_password": "${OMERO_RO_PASS}"
}
EOF

    # 4. OMOP CDM Read-Only SecretBundle
    printf "%s" "${OMOP_RO_USER}" > "${SECRETS_ROOT}/hospital-omop/username"
    printf "%s" "${OMOP_RO_PASS}" > "${SECRETS_ROOT}/hospital-omop/password"

    find "${SECRETS_ROOT}" -type f -exec chmod 0600 {} +
    echo "✅ Created protected SecretBundles under ${SECRETS_ROOT} (file://)"
    echo "   Reference in proxy.yaml / vfs.yaml: secret_ref: \"file://${SECRETS_ROOT}/hospital-fhir\""

elif [[ "${MODE}" == "k8s" ]]; then
    if [[ "${DRY_RUN}" == "true" ]]; then
        echo "[DRY-RUN] Would create Kubernetes Secrets in namespace '${NAMESPACE}':"
        echo "  - k8s://${NAMESPACE}/hospital-fhir-secret"
        echo "  - k8s://${NAMESPACE}/hospital-vna-secret"
        echo "  - k8s://${NAMESPACE}/hospital-omero-secret"
        echo "  - k8s://${NAMESPACE}/hospital-omop-ro-secret"
        exit 0
    fi

    kubectl create namespace "${NAMESPACE}" --dry-run=client -o yaml | kubectl apply -f -

    kubectl -n "${NAMESPACE}" create secret generic hospital-fhir-secret \
        --from-literal=client_id="${FHIR_CLIENT_ID}" \
        --dry-run=client -o yaml | kubectl apply -f -

    kubectl -n "${NAMESPACE}" create secret generic hospital-vna-secret \
        --from-literal=client_id="${VNA_CLIENT_ID}" \
        --from-literal=client_secret="${VNA_CLIENT_SECRET}" \
        --dry-run=client -o yaml | kubectl apply -f -

    kubectl -n "${NAMESPACE}" create secret generic hospital-omero-secret \
        --from-literal=rw_username="${OMERO_RW_USER}" \
        --from-literal=rw_password="${OMERO_RW_PASS}" \
        --from-literal=ro_username="${OMERO_RO_USER}" \
        --from-literal=ro_password="${OMERO_RO_PASS}" \
        --dry-run=client -o yaml | kubectl apply -f -

    kubectl -n "${NAMESPACE}" create secret generic hospital-omop-ro-secret \
        --from-literal=username="${OMOP_RO_USER}" \
        --from-literal=password="${OMOP_RO_PASS}" \
        --dry-run=client -o yaml | kubectl apply -f -

    echo "✅ Created Kubernetes Secrets in namespace '${NAMESPACE}' (k8s://${NAMESPACE}/hospital-*-secret)"
else
    echo "❌ Unsupported --mode '${MODE}' (expected 'k8s' or 'file')" >&2
    exit 1
fi
