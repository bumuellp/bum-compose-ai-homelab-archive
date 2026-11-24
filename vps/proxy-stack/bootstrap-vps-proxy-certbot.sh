#!/usr/bin/env bash
set -euo pipefail

usage() {
    echo "Usage: $(basename "$0") <domain> <email>" >&2
    echo "Example: $(basename "$0") claw.example.com admin@example.com" >&2
}

if [[ $# -ne 2 ]]; then
    usage
    exit 1
fi

DOMAIN="$1"
EMAIL="$2"
STACK_PATH="${STACK_PATH:-/opt/stacks/proxy-stack}"
SERVICE_NAME="${SERVICE_NAME:-vps-proxy.service}"
COMPOSE_FILE="$STACK_PATH/docker-compose.yml"
CERTBOT_IMAGE="${CERTBOT_IMAGE:-certbot/certbot}"

if [[ ! -d "$STACK_PATH" ]]; then
    echo "Error: stack path not found at $STACK_PATH" >&2
    exit 1
fi

if [[ ! -f "$COMPOSE_FILE" ]]; then
    echo "Error: docker compose file not found at $COMPOSE_FILE" >&2
    exit 1
fi

if ! command -v docker >/dev/null 2>&1; then
    echo "Error: docker is required" >&2
    exit 1
fi

if ! command -v systemctl >/dev/null 2>&1; then
    echo "Error: systemctl is required" >&2
    exit 1
fi

if ! command -v curl >/dev/null 2>&1; then
    echo "Error: curl is required for sanity checks" >&2
    exit 1
fi

ensure_port_80_open() {
    if ! command -v ufw >/dev/null 2>&1; then
        echo "[*] ufw not installed; skipping firewall adjustment"
        return 0
    fi

    if ! ufw status | grep -q "Status: active"; then
        echo "[*] ufw inactive; skipping firewall adjustment"
        return 0
    fi

    if ufw status numbered | grep -Eq "80/tcp.*ALLOW|ALLOW.*80/tcp"; then
        echo "[*] ufw already allows port 80/tcp"
        return 0
    fi

    echo "[*] Allowing port 80/tcp for ACME validation"
    ufw allow 80/tcp comment "certbot access for $DOMAIN"
}

run_sanity_checks() {
    echo "[*] Verifying systemd service state"
    systemctl is-active --quiet "$SERVICE_NAME"

    echo "[*] Verifying compose services"
    docker compose -f "$COMPOSE_FILE" ps

    echo "[*] Verifying HTTPS reachability for $DOMAIN"
    curl --fail --silent --show-error --location --max-redirs 10 --head "https://$DOMAIN/" >/dev/null
}

run_certbot_issue() {
    local certbot_args=("certonly" "--non-interactive" "--agree-tos" "--email" "$EMAIL" "--rsa-key-size" "4096" "-d" "$DOMAIN")

    if systemctl is-active --quiet "$SERVICE_NAME"; then
        echo "[*] Using webroot challenge via running nginx"
        certbot_args+=("--webroot" "-w" "/var/www/certbot")
        docker run --rm \
            --network host \
            -v "$STACK_PATH/certbot/conf:/etc/letsencrypt" \
            -v "$STACK_PATH/certbot/www:/var/www/certbot" \
            "$CERTBOT_IMAGE" "${certbot_args[@]}"
    else
        echo "[*] Using standalone challenge because $SERVICE_NAME is not active"
        docker run --rm --network host \
            -v "$STACK_PATH/certbot/conf:/etc/letsencrypt" \
            "$CERTBOT_IMAGE" certonly --standalone \
            --non-interactive --agree-tos \
            --email "$EMAIL" \
            --rsa-key-size 4096 \
            --preferred-challenges http \
            -d "$DOMAIN"
    fi
}

echo "[*] Preparing certificate issuance for $DOMAIN"
ensure_port_80_open

echo "[*] Requesting certificate via certbot"
run_certbot_issue

echo "[*] Restarting $SERVICE_NAME"
systemctl start "$SERVICE_NAME"

run_sanity_checks

echo "[✓] Certificate bootstrap completed for $DOMAIN"
