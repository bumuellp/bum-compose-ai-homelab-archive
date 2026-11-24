#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_SCRIPT="$SCRIPT_DIR/../ci-deploy-homelab-llm-agent-update"

if [[ ! -f "$DEPLOY_SCRIPT" ]]; then
    echo "Deploy script not found: $DEPLOY_SCRIPT" >&2
    exit 1
fi

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

TEST_SCRIPT="$TMP_ROOT/ci-deploy-homelab-llm-agent-update"
STACK_PATH="$TMP_ROOT/stack"
FAKEBIN="$TMP_ROOT/fakebin"
MOCK_LOG="$TMP_ROOT/mock.log"

mkdir -p "$STACK_PATH" "$FAKEBIN"
: >"$MOCK_LOG"

sed "s|^STACK_PATH=.*$|STACK_PATH=\"$STACK_PATH\"|" "$DEPLOY_SCRIPT" >"$TEST_SCRIPT"
chmod +x "$TEST_SCRIPT"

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
if [[ "${1:-}" == "inspect" ]]; then
    echo "true"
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

    chmod +x "$FAKEBIN/id" "$FAKEBIN/podman" "$FAKEBIN/flock" "$FAKEBIN/sleep"
}

assert_contains() {
    local needle="$1"
    local haystack="$2"
    if [[ "$haystack" != *"$needle"* ]]; then
        echo "Assertion failed: expected to find '$needle' in '$haystack'" >&2
        exit 1
    fi
}

run_success_case() {
    : >"$MOCK_LOG"

    env \
        PATH="$FAKEBIN:$PATH" \
        ENABLE_CLEANUP=0 \
        MOCK_LOG="$MOCK_LOG" \
        GHCR_USERNAME="test-user" \
        "$TEST_SCRIPT" "test-pat" >"$TMP_ROOT/out-success.log" 2>&1

    local log_contents
    log_contents="$(cat "$MOCK_LOG")"
    assert_contains "podman login ghcr.io -u test-user --password-stdin" "$log_contents"
    assert_contains "podman pull ghcr.io/<your-ghcr-user>/agent-framework:latest" "$log_contents"
    assert_contains "podman compose -f" "$log_contents"
    assert_contains "up -d --no-deps agent-framework" "$log_contents"
    assert_contains "podman inspect" "$log_contents"
}

run_missing_username_case() {
    : >"$MOCK_LOG"

    set +e
    env \
        PATH="$FAKEBIN:$PATH" \
        ENABLE_CLEANUP=0 \
        MOCK_LOG="$MOCK_LOG" \
        "$TEST_SCRIPT" "test-pat" >"$TMP_ROOT/out-missing-user.log" 2>&1
    local exit_code=$?
    set -e

    if [[ $exit_code -eq 0 ]]; then
        echo "Assertion failed: missing username case should fail" >&2
        exit 1
    fi

    if ! grep -q "GHCR username missing" "$TMP_ROOT/out-missing-user.log"; then
        echo "Assertion failed: expected 'GHCR username missing' error message" >&2
        exit 1
    fi

    local log_contents
    log_contents="$(cat "$MOCK_LOG")"
    if [[ "$log_contents" == *"podman login"* ]]; then
        echo "Assertion failed: script should fail before podman login when username is missing" >&2
        exit 1
    fi
}

run_missing_stack_case() {
    : >"$MOCK_LOG"

    sed "s|^STACK_PATH=.*$|STACK_PATH=\"/nonexistent/path\"|" "$DEPLOY_SCRIPT" >"$TMP_ROOT/ci-deploy-no-stack"
    chmod +x "$TMP_ROOT/ci-deploy-no-stack"

    set +e
    env \
        PATH="$FAKEBIN:$PATH" \
        ENABLE_CLEANUP=0 \
        MOCK_LOG="$MOCK_LOG" \
        GHCR_USERNAME="test-user" \
        "$TMP_ROOT/ci-deploy-no-stack" "test-pat" >"$TMP_ROOT/out-no-stack.log" 2>&1
    local exit_code=$?
    set -e

    if [[ $exit_code -eq 0 ]]; then
        echo "Assertion failed: missing stack case should fail" >&2
        exit 1
    fi

    if ! grep -q "Stack path not found" "$TMP_ROOT/out-no-stack.log"; then
        echo "Assertion failed: expected 'Stack path not found' error message" >&2
        exit 1
    fi
}

setup_mocks
run_success_case
run_missing_username_case
run_missing_stack_case

echo "PASS: test-ci-deploy-homelab-llm-agent-update"
