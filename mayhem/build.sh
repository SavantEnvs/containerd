#!/usr/bin/env bash
#
# mayhem/build.sh — build every upstream native Go fuzz harness (testing.F) as a sanitized libFuzzer
# binary (go-118-fuzz-build, as OSS-Fuzz's compile_native_go_fuzzer_v2 does) plus the test binaries
# mayhem/test.sh runs. Targets: mayhem/targets.txt. Runs as `mayhem` in /mayhem.
#
# AIR-GAPPED (SPEC §6.5): GOMODCACHE is pinned under /opt/toolchains; GOPROXY tries that cache as a
# file proxy first, the network only for misses on the first online build.
set -euo pipefail

[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
SRC="${SRC:-/mayhem}"

: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
# OSS-Fuzz Go path is ASan-only for the libFuzzer link.
: "${SANITIZER_FLAGS=-fsanitize=address}"
: "${MAYHEM_JOBS:=$(nproc)}"
export CC CXX LIB_FUZZING_ENGINE SANITIZER_FLAGS MAYHEM_JOBS
: "${GO_DEBUG_FLAGS:=-g -gdwarf-3}"

export GOFLAGS="${GOFLAGS:--mod=mod}"
export GOPROXY="${GOPROXY:-file://$(go env GOMODCACHE)/cache/download,https://proxy.golang.org,direct}"

cd "$SRC"
go version
MOD=github.com/containerd/containerd/v2

# -mod=mod may rewrite go.mod/go.sum; put them back on exit so the tree stays as upstream has it.
BAK=$(mktemp -d)
cp go.mod go.sum "$BAK/"
trap 'cp "$BAK/go.mod" "$BAK/go.sum" "$SRC/"; rm -rf "$BAK"' EXIT

mkdir -p "$SRC/mayhem-build/tests"
SHIM_O="$SRC/mayhem-build/go_runtime_ready.o"
$CC $GO_DEBUG_FLAGS -c "$SRC/mayhem/go_runtime_ready.c" -o "$SHIM_O"
LSAN_O="$SRC/mayhem-build/lsan_off.o"
$CXX $SANITIZER_FLAGS $GO_DEBUG_FLAGS -c "$SRC/mayhem/lsan_off.cc" -o "$LSAN_O"

# Libraries the harness packages link against need -lresolv (OSS-Fuzz adds it too).
grep -v '^#' "$SRC/mayhem/targets.txt" | while read -r target func pkg; do
  echo "=== building $target ($func in $pkg) ==="
  go-118-fuzz-build -o "$SRC/mayhem-build/$target.a" -func "$func" "$MOD/$pkg"
  $CXX $SANITIZER_FLAGS $LIB_FUZZING_ENGINE $GO_DEBUG_FLAGS "$SHIM_O" "$LSAN_O" \
      "$SRC/mayhem-build/$target.a" -lresolv -o "$SRC/$target"
  nm "$SRC/$target" | grep ' T LLVMFuzzerInitialize$' >/dev/null \
    || { echo "build.sh: init-ordering shim missing from $target" >&2; exit 1; }
  rm -f "$SRC/mayhem-build/$target.a"
done

# Functional oracle: upstream's own unit tests for the parsers, built with NORMAL flags.
for pkg in pkg/filters core/remotes/docker/auth core/remotes/docker/config pkg/cap pkg/archive/compression; do
  go test -c -o "$SRC/mayhem-build/tests/$(echo "$pkg" | tr / _).test" "./$pkg"
done
echo "build.sh complete"
