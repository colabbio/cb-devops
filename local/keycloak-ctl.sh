#!/usr/bin/env bash
# ==============================================================================
# Script de Control de Keycloak Local para ColabBio (Docker)
# Soporta entorno On-Premise y federación OIDC hospitalaria.
# ==============================================================================
set -euo pipefail

CONTAINER_NAME="colabbio-local-keycloak"
IMAGE_TAG="quay.io/keycloak/keycloak:24.0.5"
PORT="8085"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REALM_FILE="${SCRIPT_DIR}/keycloak/colabbio-realm.json"

function log() {
    echo -e "\033[1;34m[KEYCLOAK-CTL]\033[0m $1"
}

function start() {
    if docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        log "Keycloak ya está ejecutándose en http://localhost:${PORT}"
        return 0
    fi

    if docker ps -a --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        log "Reiniciando contenedor existente ${CONTAINER_NAME}..."
        docker start "${CONTAINER_NAME}"
    else
        log "Iniciando nuevo contenedor ${CONTAINER_NAME} en puerto ${PORT}..."
        docker run -d \
            --name "${CONTAINER_NAME}" \
            -p "${PORT}:8080" \
            -e KEYCLOAK_ADMIN=admin \
            -e KEYCLOAK_ADMIN_PASSWORD=admin1234 \
            -e KC_PROXY_HEADERS=xforwarded \
            -e KC_HOSTNAME_STRICT=false \
            -e KC_HTTP_ENABLED=true \
            -v "${REALM_FILE}:/opt/keycloak/data/import/colabbio-realm.json:ro" \
            "${IMAGE_TAG}" \
            start-dev --import-realm
    fi

    log "Esperando que Keycloak esté disponible en http://localhost:${PORT}..."
    local attempts=0
    until curl -s "http://localhost:${PORT}/realms/colabbio/.well-known/openid-configuration" > /dev/null || [ $attempts -ge 30 ]; do
        sleep 2
        attempts=$((attempts + 1))
        echo -n "."
    done
    echo ""

    if [ $attempts -ge 30 ]; then
        log "\033[1;31mADVERTENCIA:\033[0m Keycloak tardó demasiado en iniciar. Revisa los logs con: ./keycloak-ctl.sh logs"
    else
        log "\033[1;32mKeycloak iniciado con éxito!\033[0m"
        log "Consola Admin: http://localhost:${PORT} (admin / admin1234)"
        log "Realm OIDC:    http://localhost:${PORT}/realms/colabbio"
        log "JWKS URI:      http://localhost:${PORT}/realms/colabbio/protocol/openid-connect/certs"
    fi
}

function stop() {
    log "Deteniendo contenedor ${CONTAINER_NAME}..."
    docker stop "${CONTAINER_NAME}" || true
}

function status() {
    echo "=== Estado de Keycloak Local (ColabBio) ==="
    if docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        echo "🟢 En ejecución en http://localhost:${PORT}"
        echo "Realm: colabbio"
    else
        echo "🔴 Keycloak no se encuentra en ejecución."
    fi
}

function logs() {
    docker logs -f "${CONTAINER_NAME}"
}

function get_token() {
    local username="${1:-patologo@hospital.org}"
    local password="${2:-test1234}"
    
    local response
    response=$(curl -s -X POST "http://localhost:${PORT}/realms/colabbio/protocol/openid-connect/token" \
        -H "Content-Type: application/x-www-form-urlencoded" \
        -d "grant_type=password" \
        -d "client_id=colabbio-backend" \
        -d "client_secret=ColabbioBackendClientSecret2026!" \
        -d "username=${username}" \
        -d "password=${password}")

    local token
    token=$(echo "$response" | grep -o '"access_token":"[^"]*' | cut -d'"' -f4 || true)

    if [ -n "$token" ]; then
        echo "$token"
    else
        echo "Error al obtener token para ${username}: $response" >&2
        return 1
    fi
}

case "${1:-help}" in
    start)
        start
        ;;
    stop)
        stop
        ;;
    restart)
        stop
        start
        ;;
    status)
        status
        ;;
    logs)
        logs
        ;;
    token)
        get_token "${2:-patologo@hospital.org}" "${3:-test1234}"
        ;;
    *)
        echo "Uso: ./keycloak-ctl.sh [start|stop|restart|status|logs|token <email> <password>]"
        echo ""
        echo "Usuarios clínicos precargados:"
        echo "  patologo@hospital.org     (password: test1234, rol: ROLE_PATHOLOGIST)"
        echo "  investigador@hospital.org (password: test1234, rol: ROLE_STUDY_MANAGER)"
        echo "  steward@hospital.org      (password: test1234, rol: ROLE_DATA_STEWARD)"
        echo "  auditor@hospital.org      (password: test1234, rol: ROLE_CLINICAL_AUDITOR)"
        echo "  admin@colabbio.org        (password: test1234, rol: ROLE_PLATFORM_ADMIN)"
        exit 1
        ;;
esac
