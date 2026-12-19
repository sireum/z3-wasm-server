#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"
source versions.env

NPROC="${NPROC:-$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)}"
# Exceptions in the standard format (exnref), which wasmtime and browsers read.
EH_FLAGS="-fwasm-exceptions -sWASM_LEGACY_EXCEPTIONS=0"
# Messages name source files, which must not depend on where this folder is.
PATH_FLAGS="-ffile-prefix-map=$SCRIPT_DIR=."

# Other versions build other files.
expect() {
  if [ "$2" != "$3" ]; then
    echo "$1 is $2, but versions.env asks for $3" >&2
    exit 1
  fi
}
BINARYEN_N="${BINARYEN_V#version_}"
expect Emscripten "$(emcc -dumpversion)" "$EMSDK_V"
expect Binaryen "$(wasm-opt --version | sed -E 's/^wasm-opt version ([0-9]+).*/\1/')" "${BINARYEN_N%%.*}"

echo "=== Step 1: Fetch and build Z3 ==="
if [ ! -d z3 ]; then
  git clone https://github.com/Z3Prover/z3
fi
git -C z3 checkout -f "z3-$Z3_V"
expect "The commit of z3-$Z3_V" "$(git -C z3 rev-parse HEAD)" "$Z3_COMMIT"
# Without it, a short timeout that Z3 sets while it works replaces the one of the query, and a timeout
# does not stop solvers that work for another one, as in nonlinear arithmetic.
git -C z3 apply "$SCRIPT_DIR/patches/polling-timer.patch"
# Compilers use it in place of the time of the build.
export SOURCE_DATE_EPOCH="$(git -C z3 show -s --format=%ct HEAD)"

# Without threads, timeouts have to poll the clock. Z3 also uses them in its own tactics.
rm -rf z3/build-wasm
emcmake cmake -S z3 -B z3/build-wasm \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_FLAGS="$EH_FLAGS $PATH_FLAGS" \
  -DCMAKE_CXX_FLAGS="$EH_FLAGS $PATH_FLAGS" \
  -DZ3_SINGLE_THREADED=ON \
  -DZ3_POLLING_TIMER=ON \
  -DZ3_BUILD_LIBZ3_SHARED=OFF \
  -DZ3_BUILD_EXECUTABLE=OFF \
  -DZ3_BUILD_TEST_EXECUTABLES=OFF
cmake --build z3/build-wasm --target libz3 -j "$NPROC"

echo "=== Step 2: Compile z3_server.cpp ==="
# Terms are traversed recursively, which needs more than the default stack of 64 KB.
em++ -O2 -std=c++17 $EH_FLAGS $PATH_FLAGS \
  z3_server.cpp \
  -Iz3/src/api \
  -Lz3/build-wasm \
  -lz3 \
  -sSTANDALONE_WASM \
  -sALLOW_MEMORY_GROWTH=1 \
  -sMAXIMUM_MEMORY=4GB \
  -sSTACK_SIZE=8MB \
  -o z3_server_linked.wasm

echo "=== Step 3: Resolve the imports that are not WASI ==="
wasm-as --all-features --disable-compact-imports env_stub.wat -o env_stub.wasm
wasm-opt --all-features --disable-compact-imports -O2 z3_server_linked.wasm -o z3_server_opt.wasm
wasm-merge --all-features --disable-compact-imports \
  z3_server_opt.wasm z3 \
  env_stub.wasm env \
  -o z3_server.wasm

echo "=== Build complete ==="
sha256sum z3_server.wasm
