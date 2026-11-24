#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_SCRIPT="$SCRIPT_DIR/../ci-deploy-vps-proxy"

if [[ ! -f "$DEPLOY_SCRIPT" ]]; then
    echo "Deploy script not found: $DEPLOY_SCRIPT" >&2
    exit 1
fi

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

TEST_SCRIPT="$TMP_ROOT/ci-deploy-vps-proxy"
STACK_PATH="$TMP_ROOT/stack"
STAGING_PATH="$TMP_ROOT/staging"
FAKEBIN="$TMP_ROOT/fakebin"
MOCK_LOG="$TMP_ROOT/mock.log"

mkdir -p "$STACK_PATH" "$STAGING_PATH" "$FAKEBIN"
: >"$MOCK_LOG"

sed -e "s|^STACK_PATH=.*$|STACK_PATH=\"$STACK_PATH\"|" \
    -e "s|^STAGING_PATH=.*$|STAGING_PATH=\"$STAGING_PATH\"|" \
    -e 's|/bin/systemctl|systemctl|g' \
    "$DEPLOY_SCRIPT" >"$TEST_SCRIPT"
chmod +x "$TEST_SCRIPT"

setup_mocks() {
    cat >"$FAKEBIN/rsync" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
argc="$#"
args=("$@")
src="${args[$((argc-2))]}"
dst="${args[$((argc-1))]}"
if [[ -d "$src" ]]; then
    cp -a "$src"/. "$dst"/
else
    mkdir -p "$(dirname "$dst")"
    cp -a "$src" "$dst"
fi
EOF

    cat >"$FAKEBIN/docker" <<'EOF'
#!/usr/bin/env bash
echo "docker $*" >> "$MOCK_LOG"
exit 0
EOF

    cat >"$FAKEBIN/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "systemctl $*" >> "$MOCK_LOG"
if [[ "${1:-}" == "is-active" ]]; then
    exit 0
fi
exit 0
EOF

    cat >"$FAKEBIN/flock" <<'EOF'
#!/usr/bin/env bash
echo "flock $*" >> "$MOCK_LOG"
exit 0
EOF

    cat >"$FAKEBIN/ufw-docker" <<'EOF'
#!/usr/bin/env bash
echo "ufw-docker $*" >> "$MOCK_LOG"
exit 0
EOF

    cat >"$FAKEBIN/sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

    chmod +x "$FAKEBIN/rsync" "$FAKEBIN/docker" "$FAKEBIN/systemctl" "$FAKEBIN/flock" "$FAKEBIN/ufw-docker" "$FAKEBIN/sleep"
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

run_success_case() {
    : >"$MOCK_LOG"
    mkdir -p "$STAGING_PATH/kong" "$STACK_PATH/kong"
    echo "proxy config" >"$STAGING_PATH/proxy.conf"
    cat >"$STAGING_PATH/.rsync-ignore" <<'EOF'
kong/kong.secrets.yml
kong/kong.runtime.yml
EOF
    cat >"$STAGING_PATH/kong/kong.yml" <<'EOF'
services:
  - name: test
EOF
    cat >"$STACK_PATH/kong/kong.secrets.yml" <<'EOF'
consumers:
  - username: openwebui
    keyauth_credentials:
      - key: test-key
EOF

    printf '%s' 'PROXY_ENV=ok' | env PATH="$FAKEBIN:$PATH" ENABLE_CLEANUP=0 MOCK_LOG="$MOCK_LOG" "$TEST_SCRIPT" >"$TMP_ROOT/out-success.log" 2>&1

    assert_file_contains 'proxy config' "$STACK_PATH/proxy.conf"
    assert_file_contains 'PROXY_ENV=ok' "$STACK_PATH/.env"
    assert_file_contains 'consumers:' "$STACK_PATH/kong/kong.secrets.yml"

    local log_contents
    log_contents="$(cat "$MOCK_LOG")"
    assert_contains 'docker compose pull' "$log_contents"
    assert_contains 'systemctl restart vps-proxy.service' "$log_contents"
    assert_contains 'ufw-docker allow nginx_proxy 80/tcp' "$log_contents"
    assert_contains 'ufw-docker allow nginx_proxy 443/tcp' "$log_contents"
    assert_contains 'systemctl is-active vps-proxy.service' "$log_contents"
}

run_missing_kong_secrets_case() {
    : >"$MOCK_LOG"
    rm -rf "$STAGING_PATH" "$STACK_PATH"
    mkdir -p "$STAGING_PATH/kong" "$STACK_PATH/kong"
    cat >"$STAGING_PATH/.rsync-ignore" <<'EOF'
kong/kong.secrets.yml
kong/kong.runtime.yml
EOF
    cat >"$STAGING_PATH/kong/kong.yml" <<'EOF'
services:
  - name: test
EOF

    set +e
    printf '%s' 'PROXY_ENV=ok' | env PATH="$FAKEBIN:$PATH" ENABLE_CLEANUP=0 MOCK_LOG="$MOCK_LOG" "$TEST_SCRIPT" >"$TMP_ROOT/out-missing-kong.log" 2>&1
    local exit_code=$?
    set -e

    if [[ $exit_code -eq 0 ]]; then
        echo "Assertion failed: missing Kong secrets file should fail" >&2
        exit 1
    fi

    assert_file_contains "Kong secrets overlay missing or empty" "$TMP_ROOT/out-missing-kong.log"
}

run_missing_staging_case() {
    : >"$MOCK_LOG"
    rm -rf "$STAGING_PATH"

    set +e
    printf '%s' 'PROXY_ENV=ok' | env PATH="$FAKEBIN:$PATH" ENABLE_CLEANUP=0 MOCK_LOG="$MOCK_LOG" "$TEST_SCRIPT" >"$TMP_ROOT/out-missing.log" 2>&1
    local exit_code=$?
    set -e

    if [[ $exit_code -eq 0 ]]; then
        echo "Assertion failed: missing staging path should fail" >&2
        exit 1
    fi

    assert_file_contains "Staging path not found" "$TMP_ROOT/out-missing.log"
}

setup_mocks
run_success_case
run_missing_kong_secrets_case
run_missing_staging_case

echo "PASS: test-ci-deploy-vps-proxy"
