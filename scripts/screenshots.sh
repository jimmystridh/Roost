#!/bin/zsh
# Retakes the README pictures from the demo library. Needs cwebp.
set -euo pipefail
cd "${0:A:h}/.."
shots=$PWD/build/screenshots
rm -rf "$shots"
mkdir -p "$shots" docs
swift build --product RoostDemo
scripts/build.sh debug
"$(swift build --show-bin-path)/RoostDemo" "$PWD/demo" "$shots/library"
sqlite3 "$shots/library/library.sqlite" "INSERT OR REPLACE INTO meta VALUES ('lastSync', strftime('%s', 'now'))"

tour=(
  light size:1380x860 front wait:1.5 key:j key:j wait:1.5 shot:$shots/inbox-light.png
  dark wait:1 shot:$shots/inbox-dark.png
  key:t wait:1 key:space wait:1.5 shot:$shots/triage.png key:escape
  light wait:0.5 key:j key:j key:j wait:1 key:p wait:1 shot:$shots/projects.png key:escape
  share wait:1 key:j wait:1.5 shot:$shots/sharing.png quit
)
ROOST_HOME=$shots/library ROOST_TOUR="$tour" build/Roost-debug.app/Contents/MacOS/Roost
for shot in $shots/*.png; do cwebp -quiet -q 88 "$shot" -o "docs/${shot:t:r}.webp"; done
ls -l docs
