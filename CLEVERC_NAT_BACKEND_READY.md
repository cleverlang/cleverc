# cleverc `--backend=nat`: cleverc → NatIR → clever-nat, no clang, no LLVM

Branch `feat/nat-backend` (from v4 `6d3fe73`). Backend: clever-nat `f4ae3db` (Track A),
driven through its own `bin/clever-nat compile-ir`.

## Summary

| Goal | Result |
|---|---|
| `cleverc build/exe/harness --backend=nat`, zero clang/LLVM | **Done.** The core writes NatIR; `clever-nat compile-ir` writes the signed Mach-O. A PATH guard that makes `clang`/`cc`/`ld` fail and log stays empty. |
| Zero-clang self-host, Stage 2 == Stage 3 | **Done at `-O0` (WIR path).** `c1 == c2 == c3` NatIR, stage2 == stage3 `d205d3aa…` (1,526,855 bytes). `-O2`: only the NatIR is shown to match (`c1 == c2`); stage3 was not built. |
| `tests/cases` 255/255 | **Not reached.** WIR path: **123/255**. Direct native emitter (the new default, 2 slices in): **21/255**. |
| Flagship apps | **Partial.** clever-sqlite builds and runs (WIR path): 473/500 sessions byte-identical to the Lean build. clever-sat builds and runs (WIR path): 0 differences seen in a partial sweep. redis, browser, zeclever and json do not build/run yet. |
| No regressions in the C backend | **Held.** 255/255 cases, 648/648 `err_*` rejected, C self-host fixpoint (split C stage2 == stage3, `5579e318…`). |
| `0 unsafe` / `0 extern` in `src/` | **Held.** The new `src/` files declare neither. The WIR runtime `rt/cbnat_rt.clvr` uses clever-nat's runtime intrinsics. |

## Two lowerings, and why there are two

**1. The WIR path (`--backend=nat-wir`). A checkpoint, now deprecated.**

`src/emit_nat.clvr` (1,069 lines) translates WIR into NatIR. WIR is cleverc's existing typed
lowering for Wasm/JS. Its value model is wasm32 linear memory. Each native address is
`membase + zext(i32)`, inside a 4 GiB region reserved at start-up. The heap is a bump
allocator that never frees.

What it does:
- It added to `wir_lower.clvr` (+792 lines): host capabilities (Io / Out / In / Args / Fs /
  Clock / Rng), closures, floats, `?`, buffer operations, and more.
- `rt/cbnat_rt.clvr` is a runtime written in clever-nat's runtime dialect. It holds memory,
  traps, Fs syscalls, and a `clever run` harness driven by descriptors.
- This path proved the whole pipeline and **self-hosted cleverc with zero clang**.

Per the coordinator's course correction, it is now frozen, for three reasons:
- The 4 GiB region does not use Track A's allocator or its heap limit (sqlite OOM).
- `membase+zext` addressing hides pointers from clever-nat's alias analysis, vectorizer, LICM,
  GVN and SROA.
- It throws away native records, SIMD, `calli` and stack arguments.

**2. The direct emitter (`--backend=nat`, the default).**

`src/emit_nat_direct.clvr` (1,435 lines) goes from the typed AST to native NatIR on clever-nat's
ABI. The ABI is documented in `docs/NATIVE_ABI.md`. It uses the same front-end hooks as the C
emitter: `enterCallee`, `declLocal`, `quietType`, `pickCall`.

The two slices done so far:
- Native scalars: `i1/i8/i16/i32/i64/f32/f64`.
- Checked arithmetic as `trapif`, matching the C runtime's traps.
- Control flow.
- Calls, with `&mut` scalars and buffers passed through caller stack slots.
- Native natrt buffers with reference counting and copy-on-write: `__rt_buf_new/retain/cow/push`,
  64-byte aligned from the freelist allocator.
- A native harness built on natrt's parse/print helpers.

There is no linear memory and no `mayalias`. It links only clever-nat's own `rt/natrt.clvr`.

## Receipts

### Self-host (`scripts/selfhost_nat.sh`, WIR path, clever-nat `compile-ir`)

```
-O0 (receipts/nat_selfhost_O0.txt)
85adbe9a…  c1.natir = c2.natir = c3.natir   (25 MB NatIR of all 60 cleverc sources)
d205d3aa…  stage2 = stage3                    binary fixpoint, 1,526,855 bytes
zero clang / cc / ld invocations (guard log empty)
time: stage1->stage2 48 s, stage2->stage3 (+check) 102 s
-O2 (receipts/nat_selfhost_O2.txt): c1 == c2 (d1e0ac11…): the -O2 stage2 (4,186,247 bytes, zero clang)
    reproduces the clang-built core's NatIR exactly; the stage3 build was terminated externally,
    so the -O2 binary fixpoint (stage2 == stage3) is not shown
```

The NatIR-emitting stage2 also produced byte-identical C to the clang-built core for test
programs. An earlier stop-gap loader that I built myself reached the same fixpoint
(`937f8539…`) before Track A's `compile-ir` landed. The bridge now uses Track A's.

### `tests/cases` (`scripts/run_cases_nat.sh`; the expected output is call-for-call from the Lean reference)

| path | PASS | FAIL | CFAIL |
|---|---|---|---|
| WIR → NatIR → clever-nat (`receipts/nat_wir_cases.txt`) | 123 | 131 | 1 |
| direct → NatIR → clever-nat (`receipts/nat_direct_cases.txt`) | 21 | 227 | 7 |
| C backend (unchanged, for reference) | 255 | 0 | 0 |

What the direct emitter does not lower yet, by count of constructs across the cases:
- records, tuples and enums as locals (≈670)
- `T?` and `?:` (182)
- tuple destructuring (155)
- non-scalar comparisons (135)
- `Map` / `Set`
- `when`
- string templates
- `for x in` (69)
- words and loads such as `storeLe64` (90)

What the WIR path fails on:
- missing constructs: Map/Set, `par` / `scope` / Channel, SIMD `Vec`, module-instance fields,
  string-template pieces, memory-limit traps (the bump heap), and `recursion/loop measure`
  checks
- `std_base64`, which crashes clever-nat's core at `-O0` (reported to Track A)

### Flagship apps (WIR path)

- **clever-sqlite**:
  - Lowers with 0 unsupported constructs; the binary is 870,215 bytes.
  - Against the Lean build, on the 500 sessions of its differential test (stdout, stderr, exit
    status, database bytes): **473 identical, 27 differ**. In the 27, the native build accepts a
    non-integral real such as `1.5` for an `INTEGER PRIMARY KEY` where Lean reports
    `datatype mismatch`. I did not find the root cause.
  - Its interop step stops with `trap: out of memory` (the bump heap).
- **clever-sat**:
  - Builds natively.
  - The first CNFs agree with the Lean build byte for byte.
  - A partial run of `scripts/app_sat_nat.sh` (CNFs × {plain, LRAT}) showed **0 differences**,
    plus 5 timeouts at 120 s (slow WIR code).
  - I stopped the run at the course correction.
- **clever-redis**: needs the Net capability, which is not implemented in either path. It also
  needs std's SIMD float formatting.
- **zeclever**: thousands of unlowered constructs (modules/instances, SIMD, `Vec`).
- **clever-browser**: its package configuration (`crypto` dependency) does not resolve in this
  build setup.
- **clever-json**: it is a C library with a C driver. It needs a Clever driver before a
  zero-clang build makes sense.

### Speed (direct emitter, `-O2`, harness binaries, best of 3; process start included)

| kernel | `--backend=nat` | cleverc + clang `-O2` |
|---|---|---|
| `sieve 20000000` (Buf<Bool>, COW stores) | 0.156 s | 0.154 s |
| `sumsq 1000000` (Buf<U64>, 20 passes) | 0.031 s | 0.028 s |
| `fib 35` (recursion, checked `+`) | 0.916 s | 0.389 s |

Compile time of the same file: 0.25 s (zero clang) against 0.72 s (clang).

## Remaining gaps (honest)

1. **The direct emitter is 2 slices into roughly 10.** Next, in order:
   - records/tuples/enums/`T?`/`Result` in stack slots, with SROA
   - `when` and patterns
   - Io executables on natrt's file/process/net
   - `U128`
   - strings/templates
   - Map/Set
   - closures via `faddr`/`calli`
   - SIMD `v*` ops
   - scope-exit releases (so the freelist is reused)

   Self-hosting and the apps move to it after that. Until then the WIR checkpoint is the only
   path that self-hosts.
2. **Performance.** No benchmarks of the flagship apps. The direct path's recursion overhead
   (`fib` 2.4× clang) is not yet investigated: candidates are inlining and the
   checked-arithmetic shape.
3. **x86-64.** NatIR for `--target=x64` is emitted (an ELF64 runtime header is prepared), but
   nothing was run on Linux.
4. **Track A interplay.** I found a `simplify`-pass miscompile in clever-nat's pinned commit
   (32a436f) on byte-bitmap code, plus the `std_base64` core crash on `f4ae3db`. I worked around
   the first and reported both; neither is fixed here.

## Layout

- `src/emit_nat_direct.clvr`: the direct native emitter (`cleverc nat-direct`, `nat-direct-harness`).
- `src/emit_nat.clvr`: the WIR → NatIR checkpoint (`cleverc nat`, `nat-harness`).
- `src/fltparse.clvr`: correctly rounded decimal → IEEE conversion, checked against clang on edge
  cases.
- `src/wir_lower.clvr`: WIR extensions, plus fixes that also apply to wasm/js:
  - the `fieldIndex` vs `NONE64` comparison made constants inside methods read as fields
  - quiet type errors now reach the unsupported log
- `rt/cbnat_*.clvr`: the WIR path's runtime.
- `natbridge/`: the stop-gap NatIR loader, used before `compile-ir` existed.
- `bin/cleverc`: `--backend=nat` (direct) and `--backend=nat-wir`. `CLEVER_NAT` and `NAT_RT`
  select clever-nat and its runtime.
- `scripts/`:
  - `run_cases_nat.sh`, `selfhost_nat.sh`, `nat_rt.sh`
  - `app_sat_nat.sh`, `app_sqlite_nat.sh`
  - `build_natir_core.sh`
- `docs/NATIVE_ABI.md`: the direct emitter's ABI.
