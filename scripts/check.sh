#!/bin/zsh
# Compiles once, then runs the tests and bundles the debug app side by side.
set -uo pipefail
cd "${0:A:h}/.."
swift build --build-tests 2>&1 | ag 'error:|warning:|Compiling|Build' | sort -u | tail -40
[[ ${pipestatus[1]} == 0 ]] || exit 1
swift test --skip-build > .build/swift-test.log 2>&1 & swift_tests=$!
SKIP_BUILD=1 scripts/build.sh debug & bundle=$!
failed=0
wait $swift_tests || { failed=1; cat .build/swift-test.log; }
wait $bundle || failed=1
tail -1 .build/swift-test.log
exit $failed
