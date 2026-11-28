#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
test_dir=$(mktemp -d "${TMPDIR:-/tmp/}hdmiview-tests.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT
xcrun swiftc -module-cache-path "$test_dir/ModuleCache" HDMIView/Renderer.swift Tests/Regression.swift -o "$test_dir/regression"
"$test_dir/regression"
