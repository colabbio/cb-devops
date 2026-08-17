# Changelog

## [0.2.0] - 2026-08-17

### Added
- **`charts/mcp-stack`**: Helm chart for containerized Model Context Protocol (MCP) servers (`mcp-omop` on `:8080`, `mcp-dicom` on `:8081`, `mcp-fhir`, `mcp-omero`) with HTTP + SSE transport and health probes.
- **Declarative VM Provisioning**: Added `launch-colabbio-vm.sh`, `cloud-init.yaml.template`, and `test-declarative-boot.sh` for one-command VM boot with Two-Files Stack.
- **Environment Values**: Added `environments/dev/mcp-stack-values.yaml`, `environments/stage/mcp-stack-values.yaml`, and `environments/prod/mcp-stack-values.yaml`.
- **Infrastructure Mode Values**: Added `modes/existing/mcp-stack-values.yaml` (for external hospital VNAs/OMOP like VHIO) and `modes/local/mcp-stack-values.yaml` (for in-cluster pods).
- **Ingress & PVCs**: Multi-tenant ingress routing and MedVFS persistent cache volume claims.
- **Skaffold Integration**: Registered `colabbio-mcp-stack` release into `skaffold.yaml` for `dev`, `stage`, and `prod` profiles.

## [0.1.0] - 2026-07-05

- Initial release of ColabBio module.
