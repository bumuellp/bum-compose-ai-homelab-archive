#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_SCRIPT="$SCRIPT_DIR/../ci-deploy-homelab-llm"

if [[ ! -f "$DEPLOY_SCRIPT" ]]; then
    echo "Deploy script not found: $DEPLOY_SCRIPT" >&2
    exit 1
fi

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

TEST_SCRIPT="$TMP_ROOT/ci-deploy-homelab-llm"
STACK_PATH="$TMP_ROOT/stack"
FAKEBIN="$TMP_ROOT/fakebin"
MOCK_LOG="$TMP_ROOT/mock.log"

mkdir -p "$STACK_PATH/searxng" "$STACK_PATH/mcpo" "$STACK_PATH/openclaw_data" "$FAKEBIN"
: >"$MOCK_LOG"

sed "s|^STACK_PATH=.*$|STACK_PATH=\"$STACK_PATH\"|" "$DEPLOY_SCRIPT" >"$TEST_SCRIPT"
chmod +x "$TEST_SCRIPT"

create_templates() {
    cat >"$STACK_PATH/searxng/settings.yml" <<'EOF'
server:
  secret_key: "${SEARXNG_SECRET_KEY}"
outgoing:
  proxies:
    all://:
      - "${SEARXNG_PROXY_URL}"
EOF

    cat >"$STACK_PATH/mcpo/config.json" <<'EOF'
{
  "mcpServers": {
    "github": {
      "env": {
        "GITHUB_PERSONAL_ACCESS_TOKEN": "${MCPO_GITHUB_PERSONAL_ACCESS_TOKEN}"
      }
    },
    "grafana": {
      "env": {
        "GRAFANA_URL": "${MCPO_GRAFANA_URL}",
        "GRAFANA_SERVICE_ACCOUNT_TOKEN": "${MCPO_GRAFANA_SERVICE_ACCOUNT_TOKEN}"
      }
    }
  }
}
EOF

    cat >"$STACK_PATH/openclaw_data/openclaw.json" <<'EOF'
{
  "channels": {
    "telegram": {
      "botToken": "${OPENCLAW_BOT_TOKEN}"
    }
  },
  "gateway": {
    "auth": {
      "token": "${OPENCLAW_AUTH_TOKEN}"
    }
  }
}
EOF
}

setup_mocks() {
    cat >"$FAKEBIN/id" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-un" ]]; then
    echo "homelab"
    exit 0
fi
if [[ "${1:-}" == "-u" ]]; then
    echo "1000"
    exit 0
fi
echo "unsupported id args: $*" >&2
exit 1
EOF

    cat >"$FAKEBIN/podman" <<'EOF'
#!/usr/bin/env bash
echo "podman $*" >> "$MOCK_LOG"
if [[ "${1:-}" == "login" ]]; then
    cat > /dev/null
fi
if [[ "${1:-}" == "compose" && " $* " == *" config --services "* ]]; then
    printf '%s\n' ollama mcpo searxng
fi
if [[ "${1:-}" == "compose" && " $* " == *" logs --tail 120 "* ]]; then
    echo "mock-compose-log-line for ${*: -1}"
fi
exit 0
EOF

    cat >"$FAKEBIN/docker" <<'EOF'
#!/usr/bin/env bash
echo "docker $*" >> "$MOCK_LOG"
if [[ "${1:-}" == "login" ]]; then
    cat > /dev/null
fi
exit 0
EOF

    cat >"$FAKEBIN/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "systemctl $*" >> "$MOCK_LOG"
if [[ "${1:-}" == "--user" && "${2:-}" == "restart" && "${MOCK_SYSTEMCTL_RESTART_FAIL:-0}" == "1" ]]; then
    exit 1
fi
if [[ "${1:-}" == "--user" && "${2:-}" == "is-active" ]]; then
    if [[ "${MOCK_SYSTEMCTL_IS_ACTIVE_FAIL:-0}" == "1" ]]; then
        exit 1
    fi
    exit 0
fi
exit 0
EOF

    cat >"$FAKEBIN/journalctl" <<'EOF'
#!/usr/bin/env bash
echo "journalctl $*" >> "$MOCK_LOG"
echo "mock-journal-output"
exit 0
EOF

    cat >"$FAKEBIN/flock" <<'EOF'
#!/usr/bin/env bash
echo "flock $*" >> "$MOCK_LOG"
exit 0
EOF

    cat >"$FAKEBIN/sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

    cat >"$FAKEBIN/timeout" <<'EOF'
#!/usr/bin/env bash
shift
exec "$@"
EOF

    chmod +x "$FAKEBIN/id" "$FAKEBIN/podman" "$FAKEBIN/docker" "$FAKEBIN/systemctl" "$FAKEBIN/journalctl" "$FAKEBIN/flock" "$FAKEBIN/sleep" "$FAKEBIN/timeout"
}

assert_contains() {
    local needle="$1"
    local haystack="$2"
    if [[ "$haystack" != *"$needle"* ]]; then
        echo "Assertion failed: expected to find '$needle' in '$haystack'" >&2
        exit 1
    fi
}

assert_file_contains() {
    local needle="$1"
    local file_path="$2"
    if ! grep -Fq "$needle" "$file_path"; then
        echo "Assertion failed: expected $file_path to contain '$needle'" >&2
        exit 1
    fi
}

assert_file_not_contains() {
    local needle="$1"
    local file_path="$2"
    if grep -Fq "$needle" "$file_path"; then
        echo "Assertion failed: expected $file_path to not contain '$needle'" >&2
        exit 1
    fi
}

run_success_case() {
    : >"$MOCK_LOG"
    create_templates

    local env_payload
    env_payload="SEARXNG_SECRET_KEY=secret-key
SEARXNG_PROXY_URL=http://proxy.internal:8080
MCPO_GITHUB_PERSONAL_ACCESS_TOKEN=ghp_token
MCPO_GRAFANA_URL=https://grafana.internal
MCPO_GRAFANA_SERVICE_ACCOUNT_TOKEN='grafana token value'
OPENCLAW_BOT_TOKEN=telegram-bot
OPENCLAW_AUTH_TOKEN='openclaw-auth'
"

    printf '%s' "$env_payload" | env \
        PATH="$FAKEBIN:$PATH" \
        ENABLE_CLEANUP=0 \
        MOCK_LOG="$MOCK_LOG" \
        GHCR_USERNAME="test-user" \
        "$TEST_SCRIPT" "test-pat" >"$TMP_ROOT/out-success.log" 2>&1

    assert_file_contains 'secret_key: "secret-key"' "$STACK_PATH/searxng/settings.yml"
    assert_file_contains '"http://proxy.internal:8080"' "$STACK_PATH/searxng/settings.yml"
    assert_file_contains '"GITHUB_PERSONAL_ACCESS_TOKEN": "ghp_token"' "$STACK_PATH/mcpo/config.json"
    assert_file_contains '"GRAFANA_SERVICE_ACCOUNT_TOKEN": "grafana token value"' "$STACK_PATH/mcpo/config.json"
    assert_file_contains '"botToken": "telegram-bot"' "$STACK_PATH/openclaw_data/openclaw.json"
    assert_file_contains '"token": "openclaw-auth"' "$STACK_PATH/openclaw_data/openclaw.json"

    assert_file_not_contains "\${SEARXNG_SECRET_KEY}" "$STACK_PATH/searxng/settings.yml"
    assert_file_not_contains "\${MCPO_GITHUB_PERSONAL_ACCESS_TOKEN}" "$STACK_PATH/mcpo/config.json"
    assert_file_not_contains "\${OPENCLAW_BOT_TOKEN}" "$STACK_PATH/openclaw_data/openclaw.json"

    local log_contents
    log_contents="$(cat "$MOCK_LOG")"
    assert_contains "podman login ghcr.io -u test-user --password-stdin" "$log_contents"
    assert_contains "docker login ghcr.io -u test-user --password-stdin" "$log_contents"
    assert_contains "podman compose -f" "$log_contents"
    assert_contains "systemctl --user restart llm-compose.service" "$log_contents"
}

run_missing_env_case() {
    : >"$MOCK_LOG"
    create_templates

    local env_payload
    env_payload="SEARXNG_SECRET_KEY=secret-key
SEARXNG_PROXY_URL=http://proxy.internal:8080
MCPO_GITHUB_PERSONAL_ACCESS_TOKEN=ghp_token
MCPO_GRAFANA_URL=https://grafana.internal
MCPO_GRAFANA_SERVICE_ACCOUNT_TOKEN=grafana-token
OPENCLAW_AUTH_TOKEN=openclaw-auth
"

    set +e
    printf '%s' "$env_payload" | env \
        PATH="$FAKEBIN:$PATH" \
        ENABLE_CLEANUP=0 \
        MOCK_LOG="$MOCK_LOG" \
        GHCR_USERNAME="test-user" \
        "$TEST_SCRIPT" "test-pat" >"$TMP_ROOT/out-missing.log" 2>&1
    local exit_code=$?
    set -e

    if [[ $exit_code -eq 0 ]]; then
        echo "Assertion failed: missing env case should fail" >&2
        exit 1
    fi

    assert_file_contains "Missing required variable OPENCLAW_BOT_TOKEN" "$TMP_ROOT/out-missing.log"

    local log_contents
    log_contents="$(cat "$MOCK_LOG")"
    if [[ "$log_contents" == *"podman login"* ]]; then
        echo "Assertion failed: script should fail before podman login when env is incomplete" >&2
        exit 1
    fi
}

run_service_unhealthy_case() {
    : >"$MOCK_LOG"
    create_templates

    local env_payload
    env_payload="SEARXNG_SECRET_KEY=secret-key
SEARXNG_PROXY_URL=http://proxy.internal:8080
MCPO_GITHUB_PERSONAL_ACCESS_TOKEN=ghp_token
MCPO_GRAFANA_URL=https://grafana.internal
MCPO_GRAFANA_SERVICE_ACCOUNT_TOKEN='grafana token value'
OPENCLAW_BOT_TOKEN=telegram-bot
OPENCLAW_AUTH_TOKEN='openclaw-auth'
"

    set +e
    printf '%s' "$env_payload" | env \
        PATH="$FAKEBIN:$PATH" \
        ENABLE_CLEANUP=0 \
        MOCK_LOG="$MOCK_LOG" \
        MOCK_SYSTEMCTL_IS_ACTIVE_FAIL=1 \
        GHCR_USERNAME="test-user" \
        "$TEST_SCRIPT" "test-pat" >"$TMP_ROOT/out-unhealthy.log" 2>&1
    local exit_code=$?
    set -e

    if [[ $exit_code -eq 0 ]]; then
        echo "Assertion failed: unhealthy service case should fail" >&2
        exit 1
    fi

    assert_file_contains "Service llm-compose.service failed health check" "$TMP_ROOT/out-unhealthy.log"
    assert_file_contains "systemctl --user status llm-compose.service" "$TMP_ROOT/out-unhealthy.log"
    assert_file_contains "journalctl --user -u llm-compose.service" "$TMP_ROOT/out-unhealthy.log"
    assert_file_contains "podman compose ps" "$TMP_ROOT/out-unhealthy.log"
    assert_file_contains "recent logs: ollama" "$TMP_ROOT/out-unhealthy.log"
    assert_file_contains "recent logs: mcpo" "$TMP_ROOT/out-unhealthy.log"
    assert_file_contains "recent logs: searxng" "$TMP_ROOT/out-unhealthy.log"

    local log_contents
    log_contents="$(cat "$MOCK_LOG")"
    assert_contains "journalctl --user -u llm-compose.service --no-pager -n 200" "$log_contents"
    assert_contains "podman compose -f" "$log_contents"
    assert_contains "config --services" "$log_contents"
    assert_contains "logs --tail 120 ollama" "$log_contents"
    assert_contains "logs --tail 120 mcpo" "$log_contents"
    assert_contains "logs --tail 120 searxng" "$log_contents"
}

setup_mocks
run_success_case
run_missing_env_case
run_service_unhealthy_case

echo "PASS: test-ci-deploy-homelab-llm"
