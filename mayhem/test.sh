#!/usr/bin/env bash
#
# mayhem/test.sh — RUN upstream's own unit tests for the parsers (test binaries built by build.sh with
# normal flags). Counts the PASS/FAIL/SKIP lines of `-test.v`, so a neutered binary (no output) fails.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
SRC="${SRC:-/mayhem}"
cd "$SRC"

emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

pass=0; fail=0; skip=0
for pkg in pkg/filters core/remotes/docker/auth core/remotes/docker/config pkg/cap pkg/archive/compression; do
  bin="$SRC/mayhem-build/tests/$(echo "$pkg" | tr / _).test"
  [ -x "$bin" ] || { echo "test.sh: $bin missing (build.sh bug)" >&2; emit_ctrf go-test 0 1 0; exit 1; }
  out=$(cd "$SRC/$pkg" && "$bin" -test.v 2>&1); rc=$?
  p=$(grep -cE '^\s*--- PASS' <<<"$out"); f=$(grep -cE '^\s*--- FAIL' <<<"$out"); s=$(grep -cE '^\s*--- SKIP' <<<"$out")
  # A test binary that ran nothing (or exited non-zero) is a failure, not a pass.
  if [ "$p" -eq 0 ] || [ "$rc" -ne 0 ]; then f=$(( f + 1 )); echo "$out" | tail -20; fi
  pass=$(( pass + p )); fail=$(( fail + f )); skip=$(( skip + s ))
done
emit_ctrf go-test "$pass" "$fail" "$skip"
