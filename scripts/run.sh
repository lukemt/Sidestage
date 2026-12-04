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
swift build -c "$CONFIG" --product sidestage-discord
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

# Quitting Sidestage stops its helpers; kill them too in case one was left behind.
pkill -x Sidestage 2>/dev/null || true
pkill -x sidestage-discord 2>/dev/null || true
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers"
cp "$BIN_DIR/Sidestage" "$APP/Contents/MacOS/Sidestage"
cp "$BIN_DIR/sidestage-discord" "$APP/Contents/Helpers/sidestage-discord"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# Nested code first, then the bundle that seals it.
codesign --force -s "$IDENTITY" --identifier local.sidestage.discord "$APP/Contents/Helpers/sidestage-discord"
codesign --force -s "$IDENTITY" "$APP"
codesign --verify --deep --strict "$APP"
codesign -dr - "$APP" 2>&1 | grep designated

(( LAUNCH )) && open "$APP"
