#!/usr/bin/env bash
# ==============================================================================
# Script de Prueba E2E: Arranque Declarativo de SlideLab / ABMIL en ColabBio
# ==============================================================================

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
VFS_PATH="$ROOT_DIR/cb-specs/catalog/sources/slidelab-abmil-vfs.yaml"
STUDY_PATH="$ROOT_DIR/cb-specs/catalog/pipelines/slidelab-abmil-study.yaml"

echo "=================================================================="
echo "🧪 Test de Arranque Declarativo: SlideLab / ABMIL Tenant"
echo "=================================================================="
echo "• vfs.yaml:    $VFS_PATH"
echo "• study.yaml:  $STUDY_PATH"
echo "------------------------------------------------------------------"

# 1. Comprobar existencia de los archivos declarativos
if [[ ! -f "$VFS_PATH" ]]; then
    echo "❌ Error: No se encuentra $VFS_PATH"
    exit 1
fi

if [[ ! -f "$STUDY_PATH" ]]; then
    echo "❌ Error: No se encuentra $STUDY_PATH"
    exit 1
fi
echo "✅ 1. Ficheros de especificación declarativa verificados."

# 2. Ejecutar tests unitarios e integración en Maven
echo "📦 2. Ejecutando suite de pruebas de integración con Maven..."
cd "$ROOT_DIR/cb-svc-parent"
mvn test -pl cb-svc-ai -Dtest=SlideLabAbmilDeclarativeBootTest,MedVfsConfigLoaderTest

echo "=================================================================="
echo "🎉 TEST COMPLETADO CON ÉXITO: Entorno SlideLab/ABMIL autoconfigurado!"
echo "=================================================================="
