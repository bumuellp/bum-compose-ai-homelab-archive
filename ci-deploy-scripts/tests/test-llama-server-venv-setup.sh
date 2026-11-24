#!/usr/bin/env bash
# Simple test to verify the new llama-server venv setup and script execution

set -euo pipefail

# Path to the llama-server directory relative to this test script
LLAMA_SERVER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../homelab-podman/llm-stack/llama-server" && pwd)"
INIT_VENV_SCRIPT="$LLAMA_SERVER_DIR/init-venv.sh"
LOCAL_INSTALL_DIR="$HOME/.local/share/llm-stack/llama-server"
VENV_PYTHON="$LOCAL_INSTALL_DIR/venv/bin/python3"

# cleanup
trap 'rm -rf "$LOCAL_INSTALL_DIR"' EXIT

if [[ ! -d "$LLAMA_SERVER_DIR" ]]; then
    echo "[!] ERROR: llama-server directory not found: $LLAMA_SERVER_DIR" >&2
    exit 1
fi

if [[ ! -x "$INIT_VENV_SCRIPT" ]]; then
    echo "[!] ERROR: init-venv.sh not found or not executable: $INIT_VENV_SCRIPT" >&2
    exit 1
fi

# Run the init script
if ! "$INIT_VENV_SCRIPT" >/dev/null 2>&1; then
    echo "[!] ERROR: init-venv.sh failed" >&2
    exit 1
fi

if [[ ! -x "$VENV_PYTHON" ]]; then
    echo "[!] ERROR: Python interpreter not found or not executable at $VENV_PYTHON" >&2
    exit 1
fi

# Test fetch_model.py help flag
cd "$LLAMA_SERVER_DIR"
if ! "$VENV_PYTHON" fetch_model.py --help >/dev/null 2>&1; then
    echo "[!] ERROR: fetch_model.py --help failed" >&2
    exit 1
fi

# Run comprehensive test_fetch_model.py suite
TEST_PY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/test_fetch_model.py"
if ! "$VENV_PYTHON" "$TEST_PY"; then
    echo "[!] ERROR: test_fetch_model.py failed" >&2
    exit 1
fi

echo "PASS: test-llama-server-venv-setup"
