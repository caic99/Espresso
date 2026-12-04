#!/bin/bash
# Build and install the standalone CLI into a caller-writable prefix.
set -euo pipefail
if [[ $# -gt 1 ]]; then
    echo "Usage: $0 [prefix]" >&2
    exit 2
fi
if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
    echo "Usage: $0 [prefix] (default: \$HOME/.local)"
    exit 0
fi
INSTALL_PREFIX="${1:-$HOME/.local}"
# Resolve a relative prefix before changing into the source directory.
mkdir -p "$INSTALL_PREFIX"
INSTALL_PREFIX="$(cd "$INSTALL_PREFIX" && pwd)"
cd "$(dirname "$0")"
swift build -c release --product espresso
BIN_DIR="$(swift build -c release --show-bin-path)"
install -d "$INSTALL_PREFIX/bin"
install -m 755 "$BIN_DIR/espresso" "$INSTALL_PREFIX/bin/espresso"
echo "Installed $INSTALL_PREFIX/bin/espresso"
echo "Add $INSTALL_PREFIX/bin to your PATH if needed."
