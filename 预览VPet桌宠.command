#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
exec python3 scripts/preview_vpet.py
