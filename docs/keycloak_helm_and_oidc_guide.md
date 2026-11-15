# ColabBio DevOps: Keycloak Helm Chart & Declarative OIDC Federation Guide

This document describes how to configure, deploy, and manage the **Keycloak Helm Chart** in ColabBio environments (`dev`, `stage`, `prod`, and on-edge nodes).

---

## 1. Chart Location & Structure

Path: `cb-devops/cluster/charts/keycloak`

| File / Directory | Purpose |
| :--- | :--- |
| `Chart.yaml` | Helm Chart definition (Keycloak 24.0.5 Quarkus) |
| `values.yaml` | Default configuration, DB connection, roles, clients & IdP federation |
| `templates/deployment.yaml` | Keycloak Pod with `--import-realm` and health endpoints (`/auth/health/ready`) |
| `templates/service.yaml` | ClusterIP Service on 8080 (HTTP) and 8443 (HTTPS) |
| `templates/ingress.yaml` | Nginx Ingress on path `/auth` |
| `templates/realm-configmap.yaml`| Automatic JSON realm importer with 5 clinical roles and clients |
| `templates/secret.yaml` | Keycloak admin & database credentials |

---

## 2. Integration in Skaffold

Keycloak is included in `cb-devops/cluster/skaffold.yaml` under all standard profiles:
- `dev`: `cb-devops/cluster/environments/dev/keycloak-values.yaml`
- `stage`: `cb-devops/cluster/environments/stage/keycloak-values.yaml`
- `prod`: `cb-devops/cluster/environments/prod/keycloak-values.yaml`

### Running with Skaffold:
```bash
# In cb-devops/cluster
skaffold run -p dev
```

---

## 3. Declarative IdP Federation in `study.yaml`

Studies can define their institutional Identity Provider in `study.yaml`:

```yaml
iam:
  mode: "keycloak"
  keycloak:
    realm: "colabbio-slidelab"
    auth_server_url: "http://colabbio-keycloak:8080/auth"
    client_id: "colabbio-slidelab-app"
    federation:
      enabled: true
      type: "oidc"
      provider_name: "hospital-azure-ad"
      display_name: "Hospital Clinical IDP (Azure AD / Entra ID)"
      issuer_url: "https://login.microsoftonline.com/tenant-uuid/v2.0"
      client_id: "hospital-slidelab-client-id"
      client_secret_env: "HOSPITAL_IDP_CLIENT_SECRET"
      scopes: "openid email profile"
```

### Automated Translation CLI:
```bash
python3 cb-devops/scripts/colabbio_study_runner.py cb-specs/catalog/pipelines/slidelab-abmil-study.yaml --action iam
```

---

## 4. Testing & Verification

```bash
# 1. Lint Keycloak chart
helm lint cb-devops/cluster/charts/keycloak

# 2. Template test with external OIDC federation enabled
helm template test-kc cb-devops/cluster/charts/keycloak \
  --set realm.federation.enabled=true \
  --set realm.federation.clientId=azure-idp-client-123

# 3. Lint umbrella rwe-stack chart
helm lint cb-devops/cluster/charts/rwe-stack
```
