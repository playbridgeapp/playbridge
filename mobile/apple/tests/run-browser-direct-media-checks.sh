#!/bin/bash
# SPDX-License-Identifier: MPL-2.0
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/../../.." && pwd)"
build_dir="$(mktemp -d /private/tmp/playbridge-direct-media.XXXXXX)"
trap 'rm -rf "$build_dir"' EXIT
swiftc -module-cache-path "$build_dir/cache" \
  "$repo_root/mobile/apple/PlayBridge Phone/PlayBridge Phone/Browser/BrowserDirectMedia.swift" \
  "$repo_root/mobile/apple/tests/BrowserDirectMediaTests.swift" -o "$build_dir/check"
"$build_dir/check"
