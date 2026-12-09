#!/usr/bin/env bash
# 61 · AUHostCheck (group U): copies the app's real-time render code (AudioRuntime/HostedUnitRender.swift) next to
# the check, then builds and runs it. macOS only (Apple's AU instruments, AVFoundation). Arguments go to the check:
#   --require-kernel   fail when the kernel's hosted slots refuse to attach (the step-0 stub) instead of skipping
#                      the kernel paths.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
mkdir -p "$here/Sources/AUHostCheck/Shared"
cp "$root/AudioRuntime/HostedUnitRender.swift" "$here/Sources/AUHostCheck/Shared/HostedUnitRender.swift"
swift build -c release --package-path "$here" --product AUHostCheck
"$(swift build -c release --package-path "$here" --show-bin-path)/AUHostCheck" "$@"
