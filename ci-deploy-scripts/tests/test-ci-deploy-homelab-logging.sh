#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_SCRIPT="$SCRIPT_DIR/../ci-deploy-homelab-logging"

if [[ ! -f "$DEPLOY_SCRIPT" ]]; then
    echo "Deploy script not found: $DEPLOY_SCRIPT" >&2
    exit 1
fi

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

TEST_SCRIPT="$TMP_ROOT/ci-deploy-homelab-logging"
STACK_PATH="$TMP_ROOT/stack"
FAKEBIN="$TMP_ROOT/fakebin"
MOCK_LOG="$TMP_ROOT/mock.log"

mkdir -p "$STACK_PATH" "$FAKEBIN"
: >"$MOCK_LOG"

sed -e "s|^STACK_PATH=.*$|STACK_PATH=\"$STACK_PATH\"|" \
    -e 's|/bin/systemctl|systemctl|g' \
    "$DEPLOY_SCRIPT" >"$TEST_SCRIPT"
chmod +x "$TEST_SCRIPT"

setup_mocks() {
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

    cat >"$FAKEBIN/sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

    chmod +x "$FAKEBIN/docker" "$FAKEBIN/systemctl" "$FAKEBIN/flock" "$FAKEBIN/sleep"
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
    echo "#!/usr/bin/env bash" >"$STACK_PATH/amdgpu_metrics.sh"
    chmod 0644 "$STACK_PATH/amdgpu_metrics.sh"

    printf '%s' 'HOMELAB_ENV=ok' | env PATH="$FAKEBIN:$PATH" ENABLE_CLEANUP=0 MOCK_LOG="$MOCK_LOG" "$TEST_SCRIPT" >"$TMP_ROOT/out-success.log" 2>&1

    assert_file_contains 'HOMELAB_ENV=ok' "$STACK_PATH/.env"

    if [[ ! -x "$STACK_PATH/amdgpu_metrics.sh" ]]; then
        echo "Assertion failed: expected amdgpu_metrics.sh to be executable" >&2
        exit 1
    fi

    local log_contents
    log_contents="$(cat "$MOCK_LOG")"
    assert_contains 'docker compose pull' "$log_contents"
    assert_contains 'systemctl restart homelab-logging.service' "$log_contents"
    assert_contains 'systemctl is-active homelab-logging.service' "$log_contents"
}

run_missing_stack_case() {
    : >"$MOCK_LOG"
    rm -rf "$STACK_PATH"

    set +e
    printf '%s' 'HOMELAB_ENV=ok' | env PATH="$FAKEBIN:$PATH" ENABLE_CLEANUP=0 MOCK_LOG="$MOCK_LOG" "$TEST_SCRIPT" >"$TMP_ROOT/out-missing.log" 2>&1
    local exit_code=$?
    set -e

    if [[ $exit_code -eq 0 ]]; then
        echo "Assertion failed: missing stack path should fail" >&2
        exit 1
    fi

    assert_file_contains "Stack path not found" "$TMP_ROOT/out-missing.log"
}

setup_mocks
run_success_case
run_missing_stack_case

echo "PASS: test-ci-deploy-homelab-logging"
