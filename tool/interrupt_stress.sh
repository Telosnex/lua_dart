#!/usr/bin/env bash
# Builds native_test/interrupt_stress.c for this host and runs it: interrupts
# from another thread while every CPU is busy. Exits 1 if one was lost.
#
# Usage: tool/interrupt_stress.sh [interrupts]   (default 50000)
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
build_dir="${LUADART_BUILD_ROOT:-$root/build/interrupt_stress}"
tarball="$(bash "$root/tool/fetch_lua.sh")"

rm -rf "$build_dir"
mkdir -p "$build_dir/lua"
tar -xzf "$tarball" -C "$build_dir/lua" --strip-components 1
cmake -S "$root" -B "$build_dir/cmake" -DCMAKE_BUILD_TYPE=Release \
  -DLUADART_LUA_SOURCE="$build_dir/lua/src" -DLUADART_BUILD_TESTS=ON \
  >/dev/null
cmake --build "$build_dir/cmake" --target luadart_interrupt_stress \
  --parallel >/dev/null
"$build_dir/cmake/luadart_interrupt_stress" "$@"
