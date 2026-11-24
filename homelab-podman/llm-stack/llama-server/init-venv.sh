#!/usr/bin/env bash
set -euo pipefail

# Persistent venv path to avoid re-downloading on every deployment
VENV_PATH="$HOME/.local/share/llm-stack/llama-server/venv"

# Ensure the directory for the venv exists
mkdir -p "$(dirname "$VENV_PATH")"

if [ ! -d "$VENV_PATH" ]; then
    echo "[*] Creating new virtual environment at $VENV_PATH"
    python3 -m venv "$VENV_PATH"
fi

# Install requirements using the virtual environment's python directly
"$VENV_PATH/bin/python" -m pip install --upgrade pip
"$VENV_PATH/bin/python" -m pip install -r "$(dirname "$0")/requirements.txt"

echo "[+] Virtual environment ready at $VENV_PATH"
