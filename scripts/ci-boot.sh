#!/usr/bin/env bash
# Starts booting the simulator that ci-pick.sh chose. Wait for it with: xcrun simctl bootstatus "$SIM" -b
# Boot an iPhone after the build, not during it: a first boot keeps the runner's few cores busy for minutes,
# and the store build took 7 to 10 minutes beside one and 2 to 3 alone.
set -euo pipefail
# The simulator service sometimes refuses the first boot.
for try in 1 2 3; do
  xcrun simctl boot "$SIM" && break
  [ "$try" != 3 ] || { echo "::error::the simulator did not boot in 3 tries"; exit 1; }
  xcrun simctl shutdown "$SIM" || true
  sleep 10
done
