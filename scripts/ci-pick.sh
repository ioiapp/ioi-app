#!/usr/bin/env bash
# Puts the id of one of this runner's simulators in $SIM, without booting it.
# By id: a watch's name also matches the iPhones paired with it.
# Usage: ci-pick.sh RUNTIME DEVICE_NAME, e.g. ci-pick.sh iOS-26-5 "iPhone 17"
set -euo pipefail
udid=$(xcrun simctl list devices available -j |
  jq -er --arg r "com.apple.CoreSimulator.SimRuntime.$1" --arg n "$2" '[.devices[$r][] | select(.name == $n)][0].udid') ||
  { echo "::error::no $2 simulator for $1 on this runner"; exit 1; }
echo "SIM=$udid" >> "$GITHUB_ENV"
