#!/bin/bash
# Builds MacRuler and wraps the executable in a .app bundle.
#
# The bundle matters for more than tidiness: LSUIElement (menu-bar-only), the
# Accessibility permission grant, and SMAppService's "Open at Login" all key off
# a real bundle with a stable identity. Running the bare `swift build` binary
# gives you a Dock icon and no login-item support.
set -euo pipefail

CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/build/MacRuler.app"

echo "==> Building ($CONFIG)"
swift build -c "$CONFIG" --package-path "$ROOT"

BIN="$(swift build -c "$CONFIG" --package-path "$ROOT" --show-bin-path)/MacRuler"
if [[ ! -x "$BIN" ]]; then
    echo "error: expected executable at $BIN" >&2
    exit 1
fi

echo "==> Assembling bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MacRuler"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Ad-hoc signature. macOS ties the Accessibility grant to the code signature, so
# an unsigned or re-signed build shows up as a *new* app in System Settings and
# has to be re-approved. Sign with a Developer ID certificate instead if you have
# one, to keep the grant stable across rebuilds:
#   codesign --force --options runtime --sign "Developer ID Application: ..." "$APP"
SIGN_IDENTITY="${MACRULER_SIGN_IDENTITY:--}"
echo "==> Signing with identity: $SIGN_IDENTITY"
codesign --force --sign "$SIGN_IDENTITY" "$APP"

echo
echo "Built $APP"
echo "Run it with:  open \"$APP\""
