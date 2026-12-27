#!/bin/sh
# Builds dist/Taand.app. Needs Apple's Command Line Tools: xcode-select --install
set -eu
cd "$(dirname "$0")/.."

# One SDK folder without its settings file stops Swift's build system with
# "Unknown error parsing property list". The older build system copes.
OLD=
for sdk in "$(xcode-select -p)"/SDKs/*.sdk; do
  if [ -d "$sdk" ] && [ ! -e "$sdk/SDKSettings.plist" ]; then
    echo "Incomplete SDK, using the older build system: $sdk"
    OLD="--build-system native"
  fi
done

swift run $OLD taand-check
swift build $OLD -c release --product Taand

APP=dist/Taand.app
mkdir -p "$APP/Contents/MacOS"
rm -f "$APP/Contents/MacOS/Taand"   # never overwrite a copy that may be running
cp "$(swift build $OLD -c release --show-bin-path)/Taand" "$APP/Contents/MacOS/Taand"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Taand</string>
  <key>CFBundleExecutable</key><string>Taand</string>
  <key>CFBundleIdentifier</key><string>local.taand.app</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSCalendarsFullAccessUsageDescription</key>
  <string>Taand shows your next meeting in the notch. Nothing leaves your Mac.</string>
</dict>
</plist>
PLIST

# A local signature, only good on this Mac. macOS ties calendar access to it,
# so a rebuild with changed code may ask again.
codesign --force --sign - "$APP"
echo "Built $APP. Start it with: open $APP"
