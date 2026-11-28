#!/bin/zsh
# Build, bundle, sign, install to a fixed path, relaunch.
# Fixed bundle id + install path + signing identity keep the Accessibility grant
# across rebuilds. Usage: scripts/run.sh [--no-launch] [--debug]
set -euo pipefail
cd "${0:A:h}/.."

IDENTITY="${SIDESTAGE_IDENTITY:-Sidestage Local Signing}"
APP="$HOME/Applications/Sidestage.app"
CONFIG=release
LAUNCH=1
for arg in "$@"; do
  case "$arg" in
    --no-launch) LAUNCH=0 ;;
    --debug) CONFIG=debug ;;
    *) print -u2 "unknown option: $arg"; exit 2 ;;
  esac
done

security find-certificate -c "$IDENTITY" >/dev/null 2>&1 || scripts/make-signing-identity.sh

swift build -c "$CONFIG" --product Sidestage
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Sidestage"

pkill -x Sidestage 2>/dev/null || true
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Sidestage"
cp Resources/Info.plist "$APP/Contents/Info.plist"

codesign --force -s "$IDENTITY" "$APP"
codesign -dr - "$APP" 2>&1 | grep designated

(( LAUNCH )) && open "$APP"
