## 1.1.2

- Fix: `json.encode` lost data for two table shapes. A decoded empty array that got named fields encoded as `[]`; it is now an object with those fields. A string key such as `"1"` could count as the array index 1, and its value became `null`; a table with a string key is now always an object.

## 1.1.1

- Fix: `LuaInterruptHandle.trigger` from another isolate sometimes did not stop the Lua code. Lua lets a signal handler set a hook, on the same thread, but from another thread the running Lua code could miss it. On arm64 under load, about 1 interrupt in some thousands was lost, and a loop such as `while true do end` then ran until the app exited. A trigger now starts a short-lived thread that sets the hook again until it runs. `tool/interrupt_stress.sh` and the test "no interrupt is lost while every CPU is busy" check it.

## 1.1.0

- `json.null`: a light userdata that `json.encode` writes as `null`. A table cannot hold nil, so it is the way to send null in an object member or an array element. `json.decode` still gives nil for `null`.
- linux-arm64 now needs glibc 2.36 (Debian 12, Ubuntu 22.10, Raspberry Pi OS Bookworm) or newer. linux-x64 still needs 2.31.

## 1.0.0

- First stable release. Requires kiln 1.0.0, whose source key leaves out the pubspec's `version` and `description`, so a release that changes only those needs no new native build.

## 0.2.3

- Shorter package description, and a usage example for pub.dev. The README example now calls `LuaState.loadRuntime()`, which every isolate needs before its first state.

## 0.2.2

- Requires `code_assets` 2.2, `hooks` 2.2 and `kiln` 0.2. With `code_assets` 1.x, the package could not be installed with current `objective_c` and `shared_preferences_foundation`.
- The build uses the complete iOS and macOS deployment version, such as 12.3, not only the major version.

## 0.2.1

- The package no longer includes the Lua source tarballs from `third_party/`
  (about 770 KB). The build hook never used them. No code changes.

## 0.2.0

- Lua 5.5.1, up from 5.4.9. 5.4 gets no more releases. Lua code: `global`
  declarations, read-only `for` loop variables, named varargs, and floats
  that print with enough digits to read back. `global` is a keyword only at
  the start of a declaration (LUA_COMPAT_GLOBAL), so `global` as a name
  still works. `math.pow`, `math.log10` and the others of LUA_COMPAT_MATHLIB
  stay. `__le` no longer falls back to `__lt`.
- ABI 3: `luaRegistryIndex` is the new LUA_REGISTRYINDEX of Lua 5.5, and
  lua_dart.h has its own LUADART_GC* values. `LuaGcOp.step` takes the size_t
  of LUA_GCSTEP.
- `math.random` gets a random seed in every state again; string hashes keep
  their fixed seed.

## 0.1.0

- First release on pub.dev: Lua 5.4.9 behind a stable C ABI, native
  (FFI) and web (WebAssembly).
