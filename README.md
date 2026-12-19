# Z3 WASM Server

A WebAssembly build of the Z3 SMT solver with a binary stdin/stdout protocol, for use in browsers,
Node, wasmtime and other runtimes with WebAssembly exceptions. The protocol is that of
[cvc5-wasm-server](https://github.com/sireum/cvc5-wasm-server).

## Protocol

Query loop (options are provided before each query):

1. `[4-byte big-endian length][options string]` (length = 0 means shutdown)
   - e.g., `timeout=5000 smt.random_seed=1`, the parameters of Z3's command line
   - Options are separated by spaces. `-in` and `-smt2` are skipped
   - The response to a wrong option is `(error "unknown option …")`
   - To give no options, send a space
2. `[4-byte big-endian length][SMT-LIB query bytes]`
   - Response: `[4-byte big-endian length][result bytes]`

Each query gets a fresh context with only the options that come with it.

## Differences from the Z3 command line

- There is one thread. Limits such as `timeout` are checked by Z3 as it works, so a query can take
  a little longer than its limit. Parallel modes are not available.
- The only imports are functions of `wasi_snapshot_preview1`. There is no access to files.
- Memory can grow up to 4 GB.

## Prerequisites

- [Emscripten SDK](https://emscripten.org/docs/getting_started/downloads.html)
- [Binaryen](https://github.com/WebAssembly/binaryen) (for `wasm-as`, `wasm-opt`, `wasm-merge`)
- CMake and Python, for Z3

## Build

```bash
./build.sh
```

Produces `z3_server.wasm`, with exceptions in the standard format (`exnref`). Z3 uses exceptions
to run, so there is no variant without them, and GraalWasm needs a version that supports them.
It is published as `z3-server-<version>-exnref.wasm` in [sireum/rolling](https://github.com/sireum/rolling/releases/tag/z3).

`versions.env` pins the solver's commit and the tools, `patches/` has our changes to the solver, and
`build.sh` stops when a version differs. Two builds give the same file.

## Test

```bash
node test_server.mjs z3_server.wasm              # V8, the engine of Node and Chrome
node test_server.mjs z3_server.wasm --wasmtime
```
