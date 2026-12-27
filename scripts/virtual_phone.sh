#!/bin/bash
# Opens the virtual phone in a window, paired with a pretend Mac. See virtual_phone.py.
set -euo pipefail
cd "$(dirname "$0")/.."
echo "Getting the pretend Mac ready…"
(cd mac/Core && swift build --product link-check 2>&1 | grep -E "error" || true)
exec .venv/bin/python scripts/virtual_phone.py
