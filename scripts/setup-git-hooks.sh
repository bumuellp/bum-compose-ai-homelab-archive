#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

chmod +x .githooks/*
git config core.hooksPath .githooks
echo "Configured git hooks path to .githooks and made hooks executable"

cat <<'EOF'
Required hook tools:
	- shfmt
	- shellcheck
	- yamllint
	- XML checker: xmllint OR python3/py (fallback) OR WSL xmllint

Install examples:
	Ubuntu/Debian: sudo apt-get update && sudo apt-get install -y shellcheck yamllint libxml2-utils
	Fedora:        sudo dnf install -y ShellCheck yamllint libxml2
	Arch:          sudo pacman -S --needed shellcheck yamllint libxml2
	macOS (brew):  brew install shellcheck yamllint libxml2 shfmt
	Windows (PowerShell):
		winget install --id koalaman.shellcheck -e
		winget install --id mvdan.shfmt -e
		py -m pip install --user yamllint
		# XML lint options (pick one):
		#   A) WSL (recommended):
		#      wsl --install
		#      wsl sudo apt-get update ; wsl sudo apt-get install -y libxml2-utils
		#   B) Python fallback works automatically if `py` is available
		#   C) Optional MSYS2:
		#      winget install --id MSYS2.MSYS2 -e
		#      C:\msys64\usr\bin\bash.exe -lc "pacman -Syu --noconfirm && pacman -S --noconfirm --needed libxml2"
EOF
