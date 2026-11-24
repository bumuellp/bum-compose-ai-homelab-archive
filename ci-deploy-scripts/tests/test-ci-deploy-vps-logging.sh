#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_SCRIPT="$SCRIPT_DIR/../ci-deploy-vps-logging"

if [[ ! -f "$DEPLOY_SCRIPT" ]]; then
    echo "Deploy script not found: $DEPLOY_SCRIPT" >&2
    exit 1
fi

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf "$TMP_ROOT"' EXIT

TEST_SCRIPT="$TMP_ROOT/ci-deploy-vps-logging"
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

    cat >"$FAKEBIN/sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

    chmod +x "$FAKEBIN/rsync" "$FAKEBIN/docker" "$FAKEBIN/systemctl" "$FAKEBIN/flock" "$FAKEBIN/sleep"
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
    echo "vector config" >"$STAGING_PATH/vector-vps.yaml"

    printf '%s' 'LOGGING_ENV=ok' | env PATH="$FAKEBIN:$PATH" ENABLE_CLEANUP=0 MOCK_LOG="$MOCK_LOG" "$TEST_SCRIPT"

    assert_file_contains 'vector config' "$STACK_PATH/vector-vps.yaml"
    assert_file_contains 'LOGGING_ENV=ok' "$STACK_PATH/.env"

    local log_contents
    log_contents="$(cat "$MOCK_LOG")"
    assert_contains 'docker run --rm -v' "$log_contents"
    assert_contains 'timberio/vector:latest-debian validate' "$log_contents"
    assert_contains 'docker compose pull' "$log_contents"
    assert_contains 'systemctl restart vps-logging.service' "$log_contents"
    assert_contains 'systemctl is-active vps-logging.service' "$log_contents"
}

run_missing_staging_case() {
    : >"$MOCK_LOG"
    rm -rf "$STAGING_PATH"

    set +e
    printf '%s' 'LOGGING_ENV=ok' | env PATH="$FAKEBIN:$PATH" ENABLE_CLEANUP=0 MOCK_LOG="$MOCK_LOG" "$TEST_SCRIPT" >"$TMP_ROOT/out-missing.log" 2>&1
    local exit_code=$?
    set -e

    if [[ $exit_code -eq 0 ]]; then
        echo "Assertion failed: missing staging path should fail" >&2
        exit 1
    fi

    assert_file_contains "Staging path not found" "$TMP_ROOT/out-missing.log"
}

run_crowdsec_bouncer_case() {
    : >"$MOCK_LOG"
    mkdir -p "$STAGING_PATH"
    echo "vector config" >"$STAGING_PATH/vector-vps.yaml"
    echo "api_key: \${CROWDSEC_BOUNCER_KEY_FIREWALL}" >"$STAGING_PATH/crowdsec-firewall-bouncer.yaml.template"

    local custom_bouncer_dir="$TMP_ROOT/bouncers"
    mkdir -p "$custom_bouncer_dir"

    printf '%s\n' 'CROWDSEC_BOUNCER_KEY_FIREWALL=secrettoken999' |
        env PATH="$FAKEBIN:$PATH" ENABLE_CLEANUP=0 BOUNCER_TARGET_DIR="$custom_bouncer_dir" MOCK_LOG="$MOCK_LOG" "$TEST_SCRIPT"

    assert_file_contains 'api_key: secrettoken999' "$custom_bouncer_dir/crowdsec-firewall-bouncer.yaml"

    local log_contents
    log_contents="$(cat "$MOCK_LOG")"
    assert_contains 'systemctl is-active crowdsec-firewall-bouncer' "$log_contents"
    assert_contains 'systemctl restart crowdsec-firewall-bouncer' "$log_contents"
}

run_rsync_ignore_case() {
    : >"$MOCK_LOG"
    mkdir -p "$STAGING_PATH" "$STACK_PATH"
    echo "vector config" >"$STAGING_PATH/vector-vps.yaml"
    cat >"$STAGING_PATH/.rsync-ignore" <<'EOF'
crowdsec/data/
crowdsec/config/
EOF

    printf '%s' 'LOGGING_ENV=ok' | env PATH="$FAKEBIN:$PATH" ENABLE_CLEANUP=0 MOCK_LOG="$MOCK_LOG" "$TEST_SCRIPT"

    assert_file_contains 'crowdsec/data/' "$STACK_PATH/.rsync-ignore"
    assert_file_contains 'crowdsec/config/' "$STACK_PATH/.rsync-ignore"
}

run_crowdsec_config_overlay_case() {
    : >"$MOCK_LOG"
    mkdir -p "$STAGING_PATH" "$STACK_PATH"
    echo "vector config" >"$STAGING_PATH/vector-vps.yaml"

    # Simulate repo-managed CrowdSec config files in staging
    mkdir -p "$STAGING_PATH/crowdsec/config/parsers/s02-enrich"
    echo "acquis content" >"$STAGING_PATH/crowdsec/config/acquis.yaml"
    echo "whitelist content" >"$STAGING_PATH/crowdsec/config/parsers/s02-enrich/whitelists.yaml"

    # Simulate hub-installed files already on server (should NOT be deleted)
    mkdir -p "$STACK_PATH/crowdsec/config/parsers/s01-parse"
    echo "hub sshd parser" >"$STACK_PATH/crowdsec/config/parsers/s01-parse/sshd-logs.yaml"
    mkdir -p "$STACK_PATH/crowdsec/config/parsers/s02-enrich"
    echo "hub geoip parser" >"$STACK_PATH/crowdsec/config/parsers/s02-enrich/geoip-enrich.yaml"

    printf '%s' 'LOGGING_ENV=ok' | env PATH="$FAKEBIN:$PATH" ENABLE_CLEANUP=0 MOCK_LOG="$MOCK_LOG" "$TEST_SCRIPT"

    # Repo-managed files should be present
    assert_file_contains 'acquis content' "$STACK_PATH/crowdsec/config/acquis.yaml"
    assert_file_contains 'whitelist content' "$STACK_PATH/crowdsec/config/parsers/s02-enrich/whitelists.yaml"

    # Hub-installed files must survive (not deleted by rsync --delete)
    assert_file_contains 'hub sshd parser' "$STACK_PATH/crowdsec/config/parsers/s01-parse/sshd-logs.yaml"
    assert_file_contains 'hub geoip parser' "$STACK_PATH/crowdsec/config/parsers/s02-enrich/geoip-enrich.yaml"
}

setup_mocks
run_success_case
run_rsync_ignore_case
run_crowdsec_config_overlay_case
run_crowdsec_bouncer_case
run_missing_staging_case

echo "PASS: test-ci-deploy-vps-logging"
