# cleverc direct native backend: status report

Branch `feat/nat-backend`. Path: `bin/cleverc build|exe|harness --backend=nat`: cleverc's typed
program goes to `src/emit_nat_direct.clvr`, which writes NatIR, and then to
`clever-nat compile-ir` with `rt/natrt.clvr`. clever-nat is
`/Users/betterclever/projects/clever-nat`, at baf98fd (Track A, read-only here).

Nothing else is on the path:
- no WIR to NatIR emulation (deleted in 70910ab)
- no linear memory, no bump heap, no loader
- no `mayalias`
- no clang or LLVM

`src/` has 0 `unsafe` and 0 `extern`.

This is an honest snapshot, not a "done" claim. The headline gates below pass, but the case
sweep is at **187 / 255**, and two of the five flagship apps build and run natively.

## Gates

| gate | result | receipt |
|---|---|---|
| zero-clang direct self-host | **PASS**: stage2 == stage3 (SHA-256 `6456f27d…`, at 7e3f16d), c1 == c2 == c3 NatIR, under a PATH guard of failing `clang cc gcc ld ld64 lld` stubs; 14 s end to end | `scripts/selfhost_nat_direct.sh`, `receipts/nat_direct_selfhost.txt` |
| natively built cleverc is a working cleverc | its `split` C output for all of `src/` equals the C-built core's (69 files); its NatIR of itself is byte-identical | same |
| tests/cases via `--backend=nat` | **187 pass, 68 fail, 0 compile failures** of 255 (7e3f16d) | `receipts/nat_direct_cases.txt` (+ per-case lines) |
| C backend regressions | **255 / 255** cases, **648 / 648** `err_*` rejections (7e3f16d) | `scripts/run_cases.sh`, `scripts/run_errs.sh` (out/c_cases.log, out/c_errs.log) |
| clever-sat, native | 42/42 CNFs identical to the clang build; 0.29 s build | `receipts/nat_direct_apps.txt` |
| clever-sqlite, native | interop 9/9 byte-identical with `/usr/bin/sqlite3` both ways; difftest 200 sessions, same single divergence as the clang build | `receipts/nat_direct_apps.txt` |
| clever-redis | builds natively; only 4 functions (the `Net` capability: TCP, pollers, signals) compile as traps: not usable yet | see "Not done" |
| clever-browser / zeclever | not re-checked after the SIMD slice (before it, `Vec` was their main blocker) | see "Not done" |

## Performance (honest)

The clever-sat and sqlite runs have the same output as the clang build (identical CNF results;
the sqlite output md5 matches across all three builds).

| workload | native (clever-nat) | cleverc C + clang -O2 | Lean `clever` |
|---|---|---|---|
| clever-sat bv-4ed724996c363f66.cnf | 15.27 s | 7.87 s | 6.17 s |
| clever-sat bv-8a64587e58700982.cnf | 5.92 s | 2.89 s | 2.29 s |
| clever-sqlite: 60k indexed inserts + 200 range aggregates | 6.65 s | 2.07 s | 2.04 s |
| build clever-sat | 0.29 s | 2.3 s | n/a |

Native code is currently **2–3.2× slower** than clang -O2. It builds about 8× faster.

Known contributors:
- scope-exit RC releases are not emitted yet, so memory is reclaimed only at exit
- clever-nat's `factsElim` and SLP passes are off; see below
- aggregates go through stack slots, word by word

## clever-nat bugs found (Track A)

`factsElim` removes a needed bounds check after a `requires b <= a.len && 9u64 <= a.len - b`
fact, at the index exactly on the bound. Correct at -O0, wrong at -O2; turning off `simplify`,
`gvn` or `factsElim` each hides it. Minimal reproducer:
`receipts/clever-nat-factselim-repro/`. Until it is fixed, `bin/cleverc` and the self-host script
pass a pass mask without `factsElim`.

Second: the SLP vectorizer (mask bit 1024) builds vector shifts its own AArch64 instruction selection cannot select (`instruction selection failed (code 4)`), from lane-by-lane 64-bit rotations. Reproducer: `receipts/clever-nat-slp-repro/`.

`bin/cleverc` and the self-host script now pass `--passes 4294964223` (everything but `factsElim` and SLP); `CLEVERC_NAT_PASSES` overrides it.

## cleverc front-end gap found

cleverc accepts one top-level constant defined twice in a package (in two files) and silently uses one value. The native SIMD op codes collided with `emit_vec.clvr`'s `VO_*` this way (now renamed `NV_*`).

## What Step 2 delivered

Value model:
- Scalars are native. Buffers, maps and sets are natrt reference-counted headers.
- Records, tuples, payload enums, `T?`, `Result` and 128-bit integers are unboxed in stack slots,
  so SROA can promote them.
- Recursive enums are natrt RC blocks. Closures are RC environment records called through
  `faddr` / `calli`.
- No `mayalias`. `&mut` uses a caller slot, written back after the call.

Language:
- `when`, patterns, destructuring and smart casts. Casts that typing leaves for later statements
  now hold only after the statement (`if (o == null) return`).
- `?`, `?.` on any receiver, the `T?` / `Result` prelude methods, structural `==` and `<`.
- `impl Eq` is used for `==`; user and std member functions take precedence over built-ins, as
  in the C backend.
- Generic instances.
- Arguments and record fields are evaluated in source order, with defaults that name earlier
  ones.
- Value-class `requires` checks, loop measures, overflow and division traps (incl. `MIN % -1`),
  float `truncXX`, `fma`, NaN-canonical printing.
- `U128` / `I128`, `mulWide`, templates and `String` (UTF-8 validation, `codepoints()`), Bytes
  word loads and stores, ordered `Map` / `Set`.
- Chunk loops (`chunksExact` / `chunks` / `elements`, run in order) with chunk and element views.
- Range-view `&mut` arguments, copied in and out, with `overlapping borrows` checks.
- Indices are checked before the stored value is evaluated.

Capabilities on natrt:
- SIMD `Vec<T, N>`: packed lanes in a slot. Whole 16-byte chunks go through clever-nat vector ops (`add sub mul and or xor umin umax vcmpeq vcmhi vcmgt`), the rest lane by lane. Covered: constructors and loads/stores (incl. partial and big-endian), `lane`/`withLane`, masks, operators, min/max, rotates, `blend`, saturating ops, high multiplies, `eor3`/`bcax`/`xar`/`rax1`, reductions, `laneMask`/`maskBits`, `tbl16`/`lookup*`, `shuffle`/`shuffle2`, `concat`/halves, `mulWide*`, (de)interleave.
- `copyFrom` and `fill` on views, `unsafe { }` blocks, diverging (`Never`) operands.

Capabilities on natrt:
- `Io`, `Out`, `In`, `Args`, `Fs` (including sorted `Fs.entry` through `getdirentries64` /
  `getdents64`), `Clock`, `Rng`.
- Executables of `main(io)`.

Harness:
- Every readable argument type, through generated `nat_rd_<t>` readers over Clever helpers
  (`src/nat_harness.clvr`, the C harness's `clv_rd_*` rules).
- Raw-byte arguments in the reference layout, with boundary invariant checks.
- Final values of `&mut` parameters are printed.

Check helpers for Track C: bounds checks go through `dzElemAddr` (`trap #4`) and overflow
checks through `Dz.checked` / `Dz.rangeCheck`. Canonical `for (i in 0 until n)` induction loops
are kept for clever-nat's loop BCE.

## Not done (the remaining 68 cases and three apps)

- **SIMD `Vec`, the rest**: `compressLanes`, the AES / crypto intrinsics, some memory forms (`vec_mem`, `vec_split`, `vec_compress`, `hw_aes`, `sec_hw`, `par_vec`, some `gpu_*`).
- **Concurrency**: `par`, `scope`, `Channel`, actors, `Locked`, `Atomic` (`conc_*`,
  `shared_*`), and reduce loops (`gpu_reduce`).
- **`Net`** (TCP / poll) and `Process` capabilities.
- **`unsafe` blocks**, record views (`view_records`), derived codecs (`derive_codec*`), traits
  in generic code (`poly_trait*`, `poly_operator`, `poly_by`), custom `Show` in templates.
- Map `update` with lambdas and some map edge methods; std modules that use these (hash,
  hashmap, json, strings, io_buf, base64, fixed: partial).
- Heap limits (`@limits(heap = ..)`, trap `out of memory`), recursion measures, the
  `stack overflow` trap, and scope-exit RC release (reclaiming memory before exit).
- `Track C` hook-up (`src/emit_range.clvr` lives on another branch).

Nothing has been pushed. Every slice is a commit on `feat/nat-backend`.
