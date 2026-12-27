#!/usr/bin/env bash
# Runs retry.yml's step against a stand-in gh: only jobs that never got a machine are asked for again.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed -n '/^      - run: |$/,$p' "$here/../.github/workflows/retry.yml" | sed '1d; s/^          //' > "$tmp/step"
cd "$tmp"
cat > gh <<'EOF'
#!/bin/sh
case "$*" in
  'api repos/o/r/actions/runs/42/jobs?per_page=100') cat jobs ;;
  'run rerun 42 --failed') echo retry >> calls ;;
  *) echo "unexpected: $*" >&2; exit 1 ;;
esac
EOF
chmod +x gh
export PATH="$tmp:$PATH" GH_REPO=o/r RUN=42

check() { # expected call, jobs...
  local want=$1
  shift
  : > calls
  (IFS=,; echo "{\"jobs\":[$*]}") > jobs
  bash -e step > out 2>&1 && [ "$(cat calls)" = "$want" ] || { cat jobs out calls; exit 1; }
}
passed='{"conclusion":"success","steps":[{}]}'
waiting='{"conclusion":"cancelled","steps":[]}'
check retry "$waiting" "$passed" '{"conclusion":"skipped","steps":[]}'
check "" "$passed"
check "" "$waiting" '{"conclusion":"failure","steps":[{}]}'
check "" "$waiting" '{"conclusion":"timed_out","steps":[{}]}'
check "" "$waiting" '{"conclusion":"cancelled","steps":[{}]}'
echo ok
