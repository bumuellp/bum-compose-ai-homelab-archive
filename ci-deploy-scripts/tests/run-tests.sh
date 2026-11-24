#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

"$SCRIPT_DIR/test-ci-deploy-vps-proxy.sh"
"$SCRIPT_DIR/test-ci-deploy-vps-logging.sh"
"$SCRIPT_DIR/test-ci-deploy-homelab-logging.sh"
"$SCRIPT_DIR/test-ci-deploy-homelab-llm.sh"
"$SCRIPT_DIR/test-ci-deploy-homelab-llm-agent-update.sh"
"$SCRIPT_DIR/test-ci-update-host-foundations.sh"
"$SCRIPT_DIR/test-llama-server-venv-setup.sh"
