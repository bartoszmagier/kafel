#!/bin/bash
# Assembles .release/Kafel.app from the SwiftPM release build, without Xcode project generation (xcodegen) and without bash 5.
# KAFEL_CODESIGN_IDENTITY: a code signing identity name, e.g. "Apple Development". Defaults to ad-hoc signing,
# with which macOS asks for the Accessibility permission again after every rebuild.
# KAFEL_VERSION: the version to put into the app. Defaults to `git describe`.
set -euo pipefail
cd "$(dirname "$0")/.."

bundle_id="com.bartoszmagier.kafel"
identity="${KAFEL_CODESIGN_IDENTITY:--}"
version="${KAFEL_VERSION:-$(git describe --tags --always --dirty)}"
version="${version#v}"

swift build -c release --product AeroSpaceApp
swift build -c release --product kafel
bin="$(swift build -c release --show-bin-path)"

app=".release/Kafel.app"
rm -rf "$app" .release/kafel
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# SwiftPM's Swift Build backend records the deployment target (13.0) as the SDK version,
# and macOS then draws the app in the old, pre-macOS 26 compatibility look
xcrun vtool -set-build-version macos 13.0 "$(xcrun --show-sdk-version)" -replace \
    -output "$app/Contents/MacOS/Kafel" "$bin/AeroSpaceApp" 2> /dev/null
cp "$bin/kafel" .release/kafel
cp docs/config-examples/default-config.toml "$app/Contents/Resources/"

partial_plist="$(mktemp)"
xcrun actool resources/Assets.xcassets \
    --compile "$app/Contents/Resources" \
    --platform macosx \
    --minimum-deployment-target 13.0 \
    --app-icon AppIcon \
    --accent-color AccentColor \
    --output-partial-info-plist "$partial_plist" > /dev/null
rm -f "$partial_plist"

cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$bundle_id</string>
    <key>CFBundleName</key><string>Kafel</string>
    <key>CFBundleDisplayName</key><string>Kafel</string>
    <key>CFBundleExecutable</key><string>Kafel</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIconName</key><string>AppIcon</string>
    <key>NSAccentColorName</key><string>AccentColor</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$version</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

codesign --force --sign "$identity" --entitlements resources/AeroSpace.entitlements "$app"
codesign --force --sign "$identity" .release/kafel
codesign --verify --strict "$app"
echo "Built $app and .release/kafel ($version, signed with: $identity)"
