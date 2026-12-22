#!/usr/bin/env bash
set -euo pipefail

swift --version
swift build --configuration release --jobs 2
swift test --jobs 2

[[ $(.build/release/swiftdansi --version) == "$(cat .release-version)" ]] || { echo 'CLI version mismatch' >&2; exit 1; }
output=$(printf '# Release smoke\n' | .build/release/swiftdansi --no-color)
[[ "$output" == *'Release smoke'* ]] || { echo 'CLI stdin smoke failed' >&2; exit 1; }
