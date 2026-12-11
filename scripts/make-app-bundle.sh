#!/bin/bash
# Builds Stillwater and wraps it in a macOS app bundle for local use.
#
# Usage: scripts/make-app-bundle.sh
# Environment:
#   SIGN_IDENTITY  codesign identity; "-" (default) signs ad hoc. Use your own certificate, for example an
#                  "Apple Development: ..." identity from your keychain, to keep privacy permissions between builds.
#   BUNDLE_ID      bundle identifier (default app.stillwater.Stillwater)
#   VERSION        version string (default 0.1.0)
#   CONFIG         SwiftPM configuration (default release)
#   OUT            output folder (default .build/app)
#
# The bundle is not notarized. Run scripts/fetch-spine-runtimes.sh first.
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
OUT="${OUT:-.build/app}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
BUNDLE_ID="${BUNDLE_ID:-app.stillwater.Stillwater}"
VERSION="${VERSION:-0.1.0}"
APP="$OUT/Stillwater.app"

swift build -c "$CONFIG" --disable-sandbox
BIN="$(swift build -c "$CONFIG" --disable-sandbox --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"

cp "$BIN/Stillwater" "$APP/Contents/MacOS/Stillwater"
cp -R "$BIN/Stillwater_Stillwater.bundle" "$APP/Contents/Resources/"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
for library in "$BIN"/lib*.dylib; do
    cp "$library" "$APP/Contents/Frameworks/"
done

# The dylibs find each other through their own @loader_path rpath; the executable needs the Frameworks folder.
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Stillwater"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>Stillwater</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>Stillwater</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

# Sign from the inside out: libraries first, then the bundle.
for library in "$APP"/Contents/Frameworks/*.dylib; do
    codesign --force --sign "$SIGN_IDENTITY" "$library"
done
codesign --force --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict "$APP"

echo "Built $APP"
