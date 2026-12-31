#!/bin/zsh
# Opens Roost with invented bookmarks, separate from your own library.
set -euo pipefail
cd "${0:A:h}/.."
library=$PWD/build/demo-library
swift build --product RoostDemo
scripts/build.sh debug
rm -rf "$library"
"$(swift build --show-bin-path)/RoostDemo" "$PWD/demo" "$library"
open -n --env ROOST_HOME="$library" build/Roost-debug.app
