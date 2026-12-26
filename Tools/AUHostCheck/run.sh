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
# 84: the shared package file by file on every core. As one module it takes one core for 21 minutes on the Intel machine, and
# twice it did not end within the job's 45. Each file is optimised all the same.
flags=(-c release --package-path "$here" -Xswiftc -no-whole-module-optimization)
swift build "${flags[@]}" --product AUHostCheck
"$(swift build "${flags[@]}" --show-bin-path)/AUHostCheck" "$@"
