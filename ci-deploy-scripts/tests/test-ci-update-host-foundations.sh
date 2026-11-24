#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_SCRIPT="$SCRIPT_DIR/../ci-update-host-foundations"

if [[ ! -f "$DEPLOY_SCRIPT" ]]; then
    echo "Script not found: $DEPLOY_SCRIPT" >&2
    exit 1
fi

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

TEST_SCRIPT="$TMP_ROOT/ci-update-host-foundations"
STAGING_DIR="$TMP_ROOT/staging"
TARGET_UNITS="$TMP_ROOT/etc/systemd/system"
TARGET_SCRIPTS="$TMP_ROOT/usr/local/sbin"
TARGET_DEFAULTS="$TMP_ROOT/etc/default/ci-deploy"
USER_UNITS="$TMP_ROOT/user-systemd"
USER_SCRIPTS="$TMP_ROOT/user-bin"
FAKEBIN="$TMP_ROOT/fakebin"
MOCK_LOG="$TMP_ROOT/mock.log"

mkdir -p "$FAKEBIN"
: >"$MOCK_LOG"

cp "$DEPLOY_SCRIPT" "$TEST_SCRIPT"
chmod +x "$TEST_SCRIPT"

setup_mocks() {
    cat >"$FAKEBIN/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "systemctl $*" >> "$MOCK_LOG"
exit 0
EOF
    chmod +x "$FAKEBIN/systemctl"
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

run_root_mode_test() {
    : >"$MOCK_LOG"
    rm -rf "$STAGING_DIR" "$TARGET_UNITS" "$TARGET_SCRIPTS" "$TARGET_DEFAULTS"
    mkdir -p "$STAGING_DIR/units" "$STAGING_DIR/scripts" "$STAGING_DIR/defaults"

    echo "Description=Test Unit" >"$STAGING_DIR/units/test-service.service"
    echo "#!/bin/bash" >"$STAGING_DIR/scripts/test-script"
    echo "ENABLE_CLEANUP=1" >"$STAGING_DIR/defaults/ci-deploy.defaults"

    env PATH="$FAKEBIN:$PATH" \
        TARGET_UNITS_DIR="$TARGET_UNITS" \
        TARGET_SCRIPTS_DIR="$TARGET_SCRIPTS" \
        TARGET_DEFAULTS_FILE="$TARGET_DEFAULTS" \
        SYSTEMCTL_BIN="$FAKEBIN/systemctl" \
        MOCK_LOG="$MOCK_LOG" \
        "$TEST_SCRIPT" "$STAGING_DIR" >"$TMP_ROOT/out-root.log" 2>&1

    assert_file_contains "Description=Test Unit" "$TARGET_UNITS/test-service.service"
    assert_file_contains "#!/bin/bash" "$TARGET_SCRIPTS/test-script"
    assert_file_contains "ENABLE_CLEANUP=1" "$TARGET_DEFAULTS"

    if [[ ! -x "$TARGET_SCRIPTS/test-script" ]]; then
        echo "Assertion failed: script should be executable" >&2
        exit 1
    fi

    local log_contents
    log_contents="$(cat "$MOCK_LOG")"
    assert_contains "systemctl daemon-reload" "$log_contents"

    if [[ -d "$STAGING_DIR" ]]; then
        echo "Assertion failed: staging dir should be cleaned up" >&2
        exit 1
    fi
}

run_user_mode_test() {
    : >"$MOCK_LOG"
    rm -rf "$STAGING_DIR" "$USER_UNITS" "$USER_SCRIPTS"
    mkdir -p "$STAGING_DIR/units" "$STAGING_DIR/scripts"

    echo "Description=User Unit" >"$STAGING_DIR/units/user-service.service"
    echo "#!/bin/bash" >"$STAGING_DIR/scripts/user-script"

    env PATH="$FAKEBIN:$PATH" \
        TARGET_UNITS_DIR="$USER_UNITS" \
        TARGET_SCRIPTS_DIR="$USER_SCRIPTS" \
        SYSTEMCTL_BIN="$FAKEBIN/systemctl --user" \
        MOCK_LOG="$MOCK_LOG" \
        "$TEST_SCRIPT" --user "$STAGING_DIR" >"$TMP_ROOT/out-user.log" 2>&1

    assert_file_contains "Description=User Unit" "$USER_UNITS/user-service.service"
    assert_file_contains "#!/bin/bash" "$USER_SCRIPTS/user-script"

    local log_contents
    log_contents="$(cat "$MOCK_LOG")"
    assert_contains "systemctl --user daemon-reload" "$log_contents"
}

run_missing_staging_test() {
    set +e
    "$TEST_SCRIPT" "$TMP_ROOT/nonexistent" >"$TMP_ROOT/out-missing.log" 2>&1
    local exit_code=$?
    set -e

    if [[ $exit_code -eq 0 ]]; then
        echo "Assertion failed: missing staging directory should fail" >&2
        exit 1
    fi

    assert_file_contains "Staging directory not found" "$TMP_ROOT/out-missing.log"
}

setup_mocks
run_root_mode_test
run_user_mode_test
run_missing_staging_test

echo "PASS: test-ci-update-host-foundations"
