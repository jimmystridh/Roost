#!/bin/zsh
# Builds build/Roost.app. Usage: scripts/build.sh [debug|release]
set -euo pipefail
cd "${0:A:h}/.."
configuration=${1:-release}
[[ ${SKIP_BUILD:-} ]] || swift build -c "$configuration" --product Roost

app=build/Roost.app
[[ $configuration == debug ]] && app=build/Roost-debug.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/bridge"
cp ".build/$configuration/Roost" "$app/Contents/MacOS/Roost"
cp bridge/bridge.mjs bridge/normalize.mjs "$app/Contents/Resources/bridge/"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Roost</string>
  <key>CFBundleIdentifier</key><string>se.roost.Roost</string>
  <key>CFBundleExecutable</key><string>Roost</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
echo "Built $app"
