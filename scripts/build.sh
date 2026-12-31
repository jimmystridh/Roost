#!/bin/zsh
# Builds build/Roost.app. Usage: scripts/build.sh [debug|release]
set -euo pipefail
cd "${0:A:h}/.."
configuration=${1:-release}
[[ ${SKIP_BUILD:-} ]] || swift build -c "$configuration" --product Roost

app=build/Roost.app
identifier=se.roost.Roost
if [[ $configuration == debug ]]; then
  app=build/Roost-debug.app
  identifier+=.debug
fi
[[ bridge/node_modules/.package-lock.json -nt bridge/package-lock.json ]] || npm ci --prefix bridge --ignore-scripts --no-audit --no-fund --loglevel=error
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/bridge"
cp ".build/$configuration/Roost" "$app/Contents/MacOS/Roost"
cp -R bridge/bridge.mjs bridge/normalize.mjs bridge/node_modules "$app/Contents/Resources/bridge/"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Roost</string>
  <key>CFBundleIdentifier</key><string>$identifier</string>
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
