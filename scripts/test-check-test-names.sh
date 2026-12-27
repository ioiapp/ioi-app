#!/usr/bin/env bash
# A bad selector can silently omit tests from CI.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/.github/workflows" "$tmp/UITests"
workflow="$tmp/.github/workflows/app.yml"
cat > "$tmp/UITests/A.swift" <<'SWIFT'
final class AppTests: XCTestCase {
    func testA() {}
}

final class OtherTests: XCTestCase {
    func testB() {}
}
SWIFT
cat > "$tmp/UITests/C.swift" <<'SWIFT'
final class MoreTests: XCTestCase {
    func testC() {}
}
SWIFT
cat > "$workflow" <<'YAML'
      SLOW_TESTS: testA
        run: |
          for test in $SLOW_TESTS; do only+=("$flag:IOIUITests/AppTests/$test"); done
          xcodebuild -only-testing:IOIUITests/AppTests/testA "${only[@]}"
YAML
bash "$root/scripts/check-test-names.sh" "$tmp" >/dev/null
fail=0

expect_failure() {
  local expected=$1 output
  if output=$(bash "$root/scripts/check-test-names.sh" "$tmp" 2>&1) || [[ "$output" != *"$expected"* ]]; then
    echo "expected '$expected', got '$output'" >&2
    fail=1
  fi
}

for method in testRenamed testB testC; do
  echo "run: xcodebuild -only-testing:IOIUITests/AppTests/$method" > "$workflow"
  expect_failure "FAIL: no such test: IOIUITests/AppTests/$method"
done

[[ "$fail" == 0 ]] || exit 1
bash "$root/scripts/check-test-names.sh"
