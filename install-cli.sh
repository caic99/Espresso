#!/bin/bash
# Install the app and link the CLI to the same executable.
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
mkdir -p "$INSTALL_PREFIX"
INSTALL_PREFIX="$(cd "$INSTALL_PREFIX" && pwd)"
cd "$(dirname "$0")"
./make-app.sh
INSTALL_APP="$INSTALL_PREFIX/Applications/Espresso.app"
install -d "$INSTALL_PREFIX/Applications" "$INSTALL_PREFIX/bin"
ditto build/Espresso.app "$INSTALL_APP"
ln -sfn "$INSTALL_APP/Contents/MacOS/Espresso" "$INSTALL_PREFIX/bin/espresso"
echo "Installed $INSTALL_APP"
echo "Linked $INSTALL_PREFIX/bin/espresso"
echo "Add $INSTALL_PREFIX/bin to your PATH if needed."
