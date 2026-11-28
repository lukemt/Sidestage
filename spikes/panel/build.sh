#!/bin/zsh
# Builds, signs with the stable identity, installs to a fixed path and relaunches.
# Fixed bundle id + path + identity keep the Accessibility grant across rebuilds.
set -euo pipefail
cd "${0:A:h}"

IDENTITY="${SIDESTAGE_IDENTITY:-Sidestage Local Signing}"
APP="$HOME/Applications/SidestageSpike.app"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT

swiftc -O main.swift -o "$BUILD/SidestageSpike"

pkill -x SidestageSpike 2>/dev/null || true
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BUILD/SidestageSpike" "$APP/Contents/MacOS/SidestageSpike"
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.sidestage.spike</string>
  <key>CFBundleName</key><string>SidestageSpike</string>
  <key>CFBundleExecutable</key><string>SidestageSpike</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.0.1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
EOF

codesign --force -s "$IDENTITY" "$APP"
codesign -dr - "$APP" 2>&1 | grep designated

[[ "${1:-}" == "--no-launch" ]] || open "$APP"
