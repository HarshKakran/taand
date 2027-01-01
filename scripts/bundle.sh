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

mkdir -p "$APP/Contents/Resources"
cp scripts/certificate.sh "$APP/Contents/Resources/"
rm -rf "$APP/Contents/Resources/firefox" "$APP/Contents/Resources/taand-firefox.xpi"
cp -R firefox "$APP/Contents/Resources/firefox"
# The signed add-on, once Mozilla has returned it. See the README.
if [ -e taand-firefox.xpi ]; then cp taand-firefox.xpi "$APP/Contents/Resources/"; fi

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
  <string>Taand shows your events in the notch. Nothing leaves your Mac.</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>While the focus timer runs, Taand checks which page is open to block distracting ones. Addresses are never saved.</string>
</dict>
</plist>
PLIST

# macOS ties permissions to the signature. With the certificate that
# scripts/certificate.sh makes, they last. Without it, macOS may ask again
# after a build with changed code.
ID=-
if security find-identity -p codesigning | grep -q '"Taand Local Signing"'; then ID="Taand Local Signing"; fi
codesign --force --sign "$ID" "$APP"
echo "Built $APP. Start it with: open $APP"
