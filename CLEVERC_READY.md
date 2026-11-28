# cleverc — status report (v3, Track 1: full language and real-application parity)

`cleverc` is a self-hosted CleverLang compiler written in pure CleverLang: 22,658 lines in 37
files of `src/` (one package `cleverc`; still 0 `unsafe`, 0 `extern`). It compiles CleverLang
to C11 (GNU statement expressions; clang blocks for function values) linked against
CleverLang's runtime, and also runs as WebAssembly. All numbers below were measured on an
Apple M5 Max (18 cores) on 2026-11-28; every section names the script that reproduces it and
`receipts/` holds the outputs. Main is at the commit that adds this report; nothing is pushed.

| | v2 (`59a91d8`) | v3 (this report) |
|---|---|---|
| Source | 17,115 lines, 29 files | 22,658 lines, 37 files (0 `unsafe`, 0 `extern`; `scripts/leancheck.sh`: `ok: 818 functions`) |
| Differential cases (`tests/cases`) | 210 / 253 | **255 / 255** (the suite grew by 2), with the dev core, the stage2 core, and the stage2 core under ASan + UBSan with `clv_heap_used == 0` after every returning call |
| Native-only calls (`NAME.native.expect`) | not run | run, as the reference's `tools/difftest.py` does for compiled targets (bn254 pairings, raw-byte ADT arguments, a million-cell drop) |
| Real applications | clever-sat, clever-json | **+ zeclever, clever-redis, clever-sqlite, clever-browser** (all six built by cleverc and checked against their Lean builds, below) |
| Bootstrap | stage2 == stage3 | **holds**: stage2 C == stage3 C, stage2 binary == stage3 binary |
| Proofs | 16 laws, 16 `@noabort(strict)` | 16 / 16 laws proven by the Clever kernel, 16 `@noabort(strict)` functions with no trap site (`scripts/prove.sh`) |
| WebAssembly | self-host byte-identical | **still byte-identical**: in node, `cleverc.wasm` compiles cleverc's 22.7k lines in 94 ms to C identical to the native compiler's; 8/8 test programs identical |

## 1. Results

### Differential cases: 255 / 255

```sh
scripts/run_cases.sh                                                    # receipts/cases_dev.txt
CLEVERC_CORE=$PWD/out/stage2/cleverc-core scripts/run_cases.sh          # receipts/cases_stage2.txt
CHECK_HEAP=1 CFLAGS="-O1 -g -fsanitize=address,undefined -fno-sanitize-recover=undefined" \
  CLEVERC_CORE=$PWD/out/stage2/cleverc-core scripts/run_cases.sh        # receipts/cases_asan_stage2.txt
```

Each of the 255 `tests/cases/NAME.clvr` with a `NAME.expect` is compiled with the `clever
run`-style harness and every `>>> fn args` call (now including `NAME.native.expect`) is
compared byte for byte with the Lean compiler's expected output: 255 PASS, 0 FAIL, 0 CFAIL in
all three sweeps. `macro_fields.gen` has no calls; it passes by compiling (as in difftest).

What closed the 45 cases that did not pass at v2 (the mission's 43, plus
`heap_generic_borrow_share` and `adt_rec_deep`, which were added or gained native calls):

| area | cases | what was implemented |
|---|---|---|
| unsafe code (SPEC-v3 §11.4) | `unsafe_raw`, `unsafe_buf`, `unsafe_resize_uninit`, `hashmap_slots_hidden`, `std_hashmap_share`, `heap_generic_borrow_share` | `RawPtr` / `Perm`, `unsafe { }`, `alloc` / `free` / `load<T>` / `store<T>` / `offset`, token `split` / `join`, `resizeUninit`; lambdas that update a captured `var` share it (`__block`); `is Result.Ok` patterns |
| derives and traits | `derive_codec`, `derive_codec_heap`, `derive_codec_rec`, `derive_show`, `std_hash`, `std_hashmap`, `std_json`, `poly_by`, `poly_eq_more`, `poly_operator`, `poly_trait_method_generic`, `poly_trait_more` | `@derive(Hash, Codec<F>, Codec<Json>)` written out as Clever source (a port of Clever/Core/Derive.lean) and parsed like a prelude file, with the reference's codec / json preludes; marker traits (`impl Codec<Le> for U32` beside `Codec<Scale>`, chosen by the impl or bound in effect); `by` delegation; trait and impl constants (`T.W` of a generic impl); operator overloading (`plus` .. `rem`, `unaryMinus`, `get` / `set`, `x[i] += v`); user `Show` in templates and `x.show(out)` |
| compile-time evaluation | `bn254_fixed_pairing`, `bn254_sparse_cyclotomic`, `macro_fields`, `macro_fields.gen` | an interpreter of `const fun` (128-bit integers with their types, arrays, tuples, loops, `addCarry` / `mulWide` ..) for constants used as array sizes; `macro fun` + `generate` run at compile time, their text parsed |
| GPU / float / misc | `gpu_reduce`, `gpu_flt`, `gpu_tile`, `flt_fast`, `diverging`, `view_records` | `par [(gpu)] reduce [(grain = G)] for` with the reference's fixed reduction tree; `gpuLoadTile`; `FastF32` (IEEE binary32 on CPU targets) and float compound assignment; operands that always `return`; record views `X.records<R>(o, n)` and `R.SIZE` |
| capabilities | `eff_caps`, `eff_moves`, `eff_stf`, `eff_storage` | `cap class X models M`, `Storage` / `Budget`, `main(io, s: &mut Storage)`, the full host `Io` API of Clever/Prelude/io.clvr (clock, rng, every Fs and Net operation, the `*Async` forms as blocking waits) |
| concurrency | `conc_actors`, `conc_heapmsg` | one thread per spawned task, run one at a time (a baton at `send` / `receive` / `await`), blocking channels with their capacity, `trap: deadlock` |
| memory | `adt_rec_nil`, `heap_flow`, `mem_limit_heap_elem`, `mem_limit_small`, `stack_overflow`, `adt_boundary`, `adt_rec_deep` | `@limits(heap = ..)` and the reference's accounting (cost per block, growth rules, layouts, moves); the reference's stack check on recursive functions; nested value-class invariants at the boundary (also for raw-byte arguments); recursive enums dropped iteratively |
| views | `chk_axioms`, `view_alias`, `par_capture`, `par_chunks` | the run-time `overlapping borrows` check of two range views borrowed by one call; chunk loops' traps and order |

### Real applications

All six are untouched checkouts: cleverc reads them in place (or works in copies under
`/tmp/cleverc-apps` where the applications' own tools write files) and writes nothing into them.

| application | size | build | correctness vs the Lean build (and other references) | receipt |
|---|---|---|---|---|
| **zeclever** (Zcash node) | 29.8k lines in `main.clvr` + `src/` (112 files, 10 packages) + std + crypto | `bin/cleverc build main.clvr` and `tests/tests.clvr` | every fixture command of its README's test entry point: **48 / 48 identical** (stdout, exit code; ZIP 244/215 vectors, Sapling/Orchard/Sprout, Halo2, Groth16, genesis → checkpoint 400 replays, fork journals, archive imports); the CLI: 3 / 3 identical | `receipts/app_zeclever.txt` (`scripts/app_zeclever.sh`) |
| **clever-redis** | 5.0k lines | `bin/cleverc build src/main.clvr` | the redis-cli session byte-identical to Redis 7.4.2 and to the Lean build; 4 × 500 random sequences (122k commands): 0 disagree with Redis and Valkey, every reply identical to the Lean build's; 5,000 malformed frames: 0 differ; AOF crash safety (40 crashes + 8 kill -9) | `receipts/app_redis.txt` (`scripts/app_redis.sh`) |
| **clever-sqlite** | 10.9k lines | `bin/cleverc build src/main.clvr` | interop with `/usr/bin/sqlite3` 9 / 9 both ways, `PRAGMA integrity_check` ok; 500 sessions and 2,000 fuzzed files identical to the Lean build (stdout, stderr, status, database bytes); crash recovery 48 / 48 | `receipts/app_sqlite.txt` (`scripts/app_sqlite.sh`) |
| **clever-browser** | 15.5k lines + png, jpeg, http, tls13, tui packages + crypto from the store | `CLEVER_CACHE=../clever-tls13/vendor bin/cleverc build src/main.clvr` | its local test pages rendered by both builds: PNG bytes, `--dump`, render logs and `tui --snapshot`: **6 / 6 identical** (timing lines and the per-document opaque-origin nonce, which differ between two runs of one build, masked) | `receipts/app_browser.txt` (`scripts/app_browser.sh`) |
| **clever-sat** | 4.1k lines | `bin/cleverc exe sat/main.clvr` | 120 CNFs × {plain, binary LRAT}: 240 identical runs (verdicts, models, proof files) | `receipts/app_sat.txt` (`scripts/app_sat.sh`) |
| **clever-json** | 4.3k lines (SIMD) | `bin/cleverc lib json/json.clvr` | header == `dist/clever_json.h`; its C driver on all 318 JSONTestSuite files in 5 modes: identical to the Lean build | `receipts/app_json_v3.txt` (`scripts/app_json.sh`) |

What the applications needed beyond the cases: package loading through a symlinked
`vendor/cleverlang` (the driver passes `--link SRC=DST`; the core's Fs capability never follows
links), content-hash dependencies from the package store (`{ hash = "sha256:.." }`, checked
against the package's content hash exactly as the reference computes it), `.clv` files,
derived impls generated per source file (in its package, with its imports), private record
fields, `val f = f()` resolving the global, a smart-cast optional of a record with a `value`
field, `Array.fill`, moves on a diverging `?:` branch, secrecy labels of views and nested
arrays, `&Args`, and cleverc's own heap limit (`@limits(heap = 4096 MiB)` in its `main`).

### Build speed (`scripts/bench_apps.sh`, `scripts/bench.sh`; `receipts/bench.txt`)

Wall clock, stage2 core, machine load average 4–16 at the start of each measurement. "Lean"
is the buildsys-v2 `clever c F --exe --release` with its build cache emptied (cold) or warm
(edit); cleverc is `bin/cleverc build` (split units, clang -O2 in parallel, `.o` cache by
content). The 1-line edit changes a string literal of the entry file.

| workload | `.clvr → C` cleverc / Lean | cold native build cleverc / Lean | 1-line edit cleverc / Lean |
|---|---|---|---|
| zeclever (best of 1) | **0.34 s** / 106.8 s (**317×**) | **3.48 s** / 24.9 s (7.1×) | **1.54 s** / 7.73 s (5.0×) |
| clever-browser (best of 1) | **0.45 s** / 22.8 s (50×) | **2.99 s** / 9.54 s (3.2×) | **1.81 s** / 3.36 s (1.9×) |
| clever-sqlite (best of 3) | **0.080 s** / 5.98 s (75×) | **0.93 s** / 2.74 s (3.0×) | **0.50 s** / 1.26 s (2.5×) |
| clever-redis (best of 3) | **0.067 s** / 2.91 s (43×) | **0.77 s** / 1.70 s (2.2×) | **0.40 s** / 0.88 s (2.2×) |
| clever-sat (best of 3, `scripts/bench.sh`) | **0.021 s** / 1.26 s (61×) | **0.64 s** / 3.25 s (5.1×) | **0.44 s** / 3.29 s (7.4×) |
| cleverc itself (22.7k lines) | **0.094 s** / 15.1 s (161×) | **1.85 s** / 25.3 s (14×) | **0.83 s** / 33.2 s (40×) |
| the 255 test programs | **3.09 s** / 135 s (44×) | | |

(The non-release Lean `clever c --exe` of zeclever, used for the correctness runs, took
6 min 3 s for `main.clvr` and 5 min 11 s for `tests/tests.clvr`.)

### Bootstrap, proofs, WebAssembly (`receipts/bootstrap.sha256`, `receipts/prove.txt`, `receipts/wasm.txt`)

```
C: out/stage2/c == out/stage3/c (byte-identical)
1c2219748ceba7ac3c2342623ac79f2d913e560bb06b326684b0030fb5b87408  out/stage1/cleverc-core   (Lean-built)
7b3c1ee5d492395a3b3bcf4ff786dda55ed5db1e14445b995b050e9deb30c92e  out/stage2/cleverc-core
7b3c1ee5d492395a3b3bcf4ff786dda55ed5db1e14445b995b050e9deb30c92e  out/stage3/cleverc-core
0f3f8313cadf36a95072959f163a5530bd3ac9a8ec9067139354c65a41d5b02b  (all stage2 C == all stage3 C)
prove: 16 / 16 laws proven by the Clever kernel; ok: no trap site survives in any of the
       16 @noabort(strict) functions; `clever check src/main.clvr`: ok (818 functions)
wasm:  843 KB module; in node it compiles cleverc to C in 94 ms, byte-identical to the native
       compiler's (2,763,180 bytes, sha256 158b1aeb..); 8 / 8 test programs identical
```

### Static checking (`scripts/run_errs.sh`; `receipts/errs.txt`)

279 of the 648 `err_*` cases are rejected (v2: 318 of 644). As in v1 → v2, the number fell
because features got implemented: 40 of v2's rejections were "unknown type `Storage`",
"unknown function `alloc`", "this file-system operation is not supported" and the like, for
programs cleverc can now compile. Every rejection v2 made by a real rule is still made, and
these rules are new: secret `sub` offsets / lengths, record views of secret memory, private
record fields, a capability model function that is `partial` / `suspend`, a capability holder
as a record field. The remaining accepted `err_*` cases are rules cleverc does not check
(`--verify-with-lean` runs the reference's complete checker).

## 2. Honest caveats

- **Run-time speed of the generated code**: correct everywhere, but slower than the Lean
  build in buffer-heavy inner loops. The renderer of clever-browser takes ~217 ms on its acid
  test page against ~31 ms for the Lean build, and a zeclever checkpoint-400 replay 0.31 s
  against 0.03 s. Profiling the browser shows the time in clever-png's deflate (one
  `parseLazy` over 27.7 MB of filtered rows in both builds: the same work): cleverc passes
  `&Bytes` as `clv_buf **` handles, so every load and store re-reads the buffer header, while
  the reference passes `restrict` (pointer, length) pairs and uses NEON intrinsics for `Vec`.
  The word loads / stores were made inline in this version (they were out-of-line runtime
  calls); passing views as (pointer, length) pairs is the change that remains. Build times
  are not affected.
- **Concurrency**: tasks are threads that run one at a time (deterministic, the reference's
  results), `par` / `par for` / `par reduce` run sequentially, and the `*Async` network members
  block (no reactor). A task borrowing a loop-local `var` that outlives the iteration is not
  rejected.
- **Views** of buffers passed as `&mut` (including record views) are copied in and out around
  the call; the `overlapping borrows` check covers range views but not views of buffers of
  heap elements.
- **Heap accounting** follows the reference except: a value moved into a constructor / `push`
  / method argument is shared until its scope ends; `Map` / `Set` are sorted buffers; recursive
  enums keep one cell per value (charged as the reference's cells).
- **Capabilities**: model mode only (no `--caps=host` for user cap classes); `withMappedFile`
  copies instead of mapping.
- **`@derive(Eq, Ord, Show)`** generate no code: cleverc's built-in structural `==`,
  `compare()` and rendering are what those impls compute (a user `impl Show` is used).
- **Marker traits** (`Codec<Scale>` vs `Codec<Le>` on one type) pick the impl of the marker in
  effect (the enclosing impl's or a bound's); an unmarked call on a type with two impls takes
  the first declared instead of being rejected as ambiguous.
- **Packages**: content hashes are checked, but `[override]`, isolation of conflicting
  versions, lock files and `clever fetch` are not implemented.
- **Lambdas** are clang blocks; a stored closure's heap captures are outside `clv_heap_used`.
- The mission brief listed browser times of 20.1 s cold / 2.45 s edit for the Lean
  buildsys-v2; measured here on a quiet machine they were 9.54 s / 3.36 s, and those are the
  numbers in the table.

## 3. How the work was organised (for the record)

The cases were closed on `main` in this session and by three parallel branches merged into it
(concurrency and views; heap limits and stack checks; capabilities with clever-redis /
clever-sqlite); each branch was merged with main, re-swept (dev and ASan) and Lean-checked
before the merge back. Commits since v2: see `git log 59a91d8..`.

## Appendix A: architecture as of v2 (still current)


```
src/pkg.clvr       clever.toml ([package] name, [deps] name = { path = .. }), header scan
                   (package / import lines), dependency loading through [deps] (std falls
                   back to --std DIR), path folding (the Fs capability refuses `..`)
src/resolve.clvr   gnames across packages: a root file's and std's public names keep their
                   source names; another package's are `pkg::name`, private ones
                   `pkg::file::name`; resolution file > package > explicit import > `.*`
                   import (two `.*` packages declaring a name: ambiguous); visibility errors;
                   locals shadow (a name bound in a declaration is not renamed in it)
src/prelude.clvr   embedded prelude source (fsFail, net*, enum Ordering), and the reference's
                   Clever/Prelude/hw.clvr + gpu.clvr loaded as source (--prelude DIR)
src/modules.clvr   `module M(params) { .. }` / `instance X = M(args)`: each instance re-parses
                   the module's tokens; members become X$d, value parameters constants, instance
                   parameters the bound instance (functors: Quad(F: Fld))
src/emit_vec.clvr  SIMD Vec<T, N> (a struct of lanes; every operation a lane loop that clang
                   vectorizes): constructors, splat/from/loadLe/loadBe/load/loadPartial,
                   storeLe/storeBe/store/storePartial, lane arithmetic, saturating and signed
                   forms, shifts/rotations, mulHi/mulWide/mulHiDbl, comparisons, blend,
                   reductions, laneMask/maskBits, concat/halves, shuffles, lookup16/32/64,
                   tbl16, (de)interleave, compressLanes; byte words of arrays; views:
                   X.sub(o, n) passed as &mut (copied in and out), copyFrom, fill, Array.sub
src/emit_lambda.clvr  function types `(A, &B) -> R` / `Fn<..>`, lambdas, function values
                   (clang blocks: inline literals see the enclosing locals; escaping ones are
                   Block_copy'd; a `var` a lambda assigns is __block)
src/emit_conc.clvr structured concurrency on a sequential schedule: par(..), scope/spawn/await,
                   locked/actor classes, Locked/ActorRef/Atomic boxes, Channel queues
src/secrecy.clvr   the static checks of §4 (secrecy labels, moves, call borrows, declaration
                   rules)
emit_fn.clvr       recursion measures (`decreases (..)` of functions, lexicographic, checked
                   at entry within the recursive group: SCCs of the call graph), externs
                   (`models g`; a weak trapping stub otherwise), `cleverc lib` (the C export
                   ABI of `clever header`: (pointer, length) pairs, a header next to the C)
wasm/              cleverc as WebAssembly: freestanding libc shim, a size-class heap over
                   memory.grow, an in-memory Fs host, 128-bit compiler-rt helpers, the node
                   driver run.mjs
```

Smaller additions: `val (..) = io` and record destructuring; `Buf<T>.zeros` (v1 silently
returned an empty buffer); `String(b)`, `copyRange`, `toBuf`, `swapWith`, `compareTo` on any
buffer, `codepoints()`, `isPlain<T>()`, `isWord<T>()`, `byteSwap`; extension members of
scalars and floats (std's `F64.exp`, `toStr`, `toFixed`) and `Bytes` → `Buf<T>` extensions;
user `impl Eq` used by `==`; built-in structural `compare()`; field defaults over earlier
fields; named arguments evaluated in source order; `X.chunks(k)` (run-time size) and chunk
loops over views, arrays and enclosing chunks; harness `\uXXXX` / `\xHH` string arguments.

Bugs fixed on the way (all pre-existing in v1): `x.value` on a record local returned the
record (taken for a smart-cast optional's `.value`); the harness dropped owned heap arguments
the callee had already dropped (a double free); a field of a temporary lost the temporary's
declaration (C did not compile); a record and an enum reaching each other through a buffer
were typedef'd in the wrong order.

v3 adds: `src/derive.clvr` (derives, `by`, the per-file generated sources), `src/emit_traits.clvr` (operators, `get`/`set`, diverging operands, `par reduce`, `gpuLoadTile`), `src/consteval.clvr` (`const fun` and `macro fun` at compile time), `src/emit_unsafe.clvr`, `src/sha256.clvr` (package content hashes), `src/emit_caps.clvr` / `src/emit_app.clvr` (capabilities), `src/emit_records.clvr` (record views).

## Appendix B: the static checks of v2 (still made)

The rules v2 introduced (the v3 additions are in §1, "Static checking"):

- **secrecy** (`src/secrecy.clvr`, the reference's `Core/Secrecy` rules): labels from
  `Secret<..>` declarations (parameters, results, fields, annotations, elements of arrays and
  slices), inferred for unannotated locals; *no secret control flow* (if / when / while
  conditions, `&&` / `||`, `for` bounds, `ctz` / `clz`), *no secret addresses* (indices, load
  and store offsets, `sub` ranges, lookup indices, `compressLanes`), *no secret traps*
  (checked `+ - *`, `/`, `%`, negation, shifts / rotations by a secret amount, `checked..()`,
  loop measures), *no leak by typing* (arguments, results, record fields, assignments,
  stores, `fill` / `push` / `copyFrom` / vector stores into public memory, `&mut` borrows must
  match exactly); `@hw` intrinsics take and give secrets; enum fields cannot be secret;
- **moves**: a heap value or a capability used where an owned value is taken (`val`,
  assignment, owned arguments, constructors) is moved; reading it again is an error that
  names the move; `if` / `when` branches start from the same state and join (a diverging
  branch does not count); an outer local moved in a loop body and not reassigned there is
  moved on the next iteration; task / actor / lock handles are copied, not moved;
- **borrows of one call**: a place borrowed `&mut` by one argument cannot be borrowed by
  another (two `X.sub(..)` views of one buffer are left to the run-time check, as in the
  reference);
- **assignability**: `val` locals and by-value parameters cannot be assigned, written
  through or borrowed `&mut`; `par for` bodies cannot write outer locals;
- **exhaustiveness**: a `when` over an enum that gives a value must cover every variant (or
  have `else`); an `if` without `else` cannot end a function with a result;
- **declarations**: reserved vector intrinsic names, where `Vec` and tuple types may appear,
  `decreases` measures are `U8 .. U64`, heap elements are not moved out of local buffers,
  `Secret<Secret<T>>`, visibility of imports, unknown packages.

None of these rejects any of the 255 passing programs, cleverc's own sources or the six
applications (cleverc checks its own 22.7k lines with them on every self-build); the
reference's complete checking remains `--verify-with-lean`.
