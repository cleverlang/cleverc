# cleverc — status report (v2)

`cleverc` is a self-hosted CleverLang compiler written in pure CleverLang: 17,115 lines in 29
files of `src/` (one package `cleverc`; 0 `unsafe`, 0 `extern`). It compiles CleverLang to
C11 (with GNU statement expressions and, for function values, clang blocks) that links
against CleverLang's own runtime, and is built with clang. It now also runs as WebAssembly.
All numbers were measured on an Apple M5 Max (18 cores) on 2026-11-28; every section names the
script that reproduces it, and `receipts/` holds the outputs.

| | v1 (`e0e50f3`) | v2 (this report) |
|---|---|---|
| Source | 11,658 lines, 21 files | 17,115 lines, 29 files (still 0 `unsafe`, 0 `extern`) |
| Packages | one package; `import` parsed, not resolved | `clever.toml` `[package]`/`[deps]`, `import p.*` / `p.x` / `p.{x, y}`, visibility, `pkg::name` gnames, `std` (`--std`), modules and instances |
| Real applications | none | **clever-sat**: 360 CNFs × {plain, binary LRAT} = 720 runs byte-identical to the Lean build (stdout, exit code, proof file); **clever-json**: C ABI identical to `clever header`, JSONTestSuite identical in 5 modes, its 20,000-input `difftest.py` passes at -O2 and under ASan/UBSan |
| Differential cases (`tests/cases`, runnable) | 110 / 248 | **210 / 253** (31,456 calls; the suite grew by 5 cases) |
| … under ASan + UBSan, `clv_heap_used == 0` after every returning call | 110 | **210** (the same 210) |
| … with the stage2 (self-built) compiler | 110 | **210** (the same 210) |
| Negative cases (`err_*`) rejected | 310 / 644 (see §4: inflated by unsupported features) | **318 / 644**, by real checks (secrecy, moves, borrows, assignability, exhaustiveness, …) |
| Parser | 882 / 892 files | 887 / 897 files |
| Bootstrap fixpoint | stage2 C == stage3 C, binaries equal | **holds**: stage2 C == stage3 C (35 files), stage2 binary == stage3 binary |
| Proofs (Lean 4 trust root) | 12 laws, 13 `@noabort(strict)` | **16 / 16 laws** proven by the Clever kernel, **16** `@noabort(strict)` functions |
| WebAssembly (stretch) | — | **achieved**: cleverc's own C → `wasm32` (507 KB); in node it compiles cleverc's 17k lines in 74 ms to C **byte-identical** to the native compiler's |

## 1. What changed (architecture additions)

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

## 2. Goal 1: packages and real applications

```sh
scripts/multipkg.sh        # tests/multipkg: app -> geo, util (geo -> util); output == Lean clever's;
                           # importing an `internal` name is rejected by both
scripts/app_sat.sh 300     # clever-sat by cleverc vs by Lean clever: receipts/app_sat.txt
```

**Packages.** `cleverc` reads the manifest next to the entry file (or the nearest one above
it for a header-less file with imports), loads every imported package's directory (its
`.clvr` files, sorted), follows each package's own `[deps]`, and resolves names with
package-qualified gnames and visibility (`public` / `internal` / `private`). `import std.*`
finds `lib/std` through `[deps]` or the driver's `--std`. The differential suite exercises
this on the real libraries: 24 cases import `std`, and `gen_safegcd` / `gpu_msm` import
modules of `lib/crypto` (instantiated in the test file or in `crypto` itself).

**clever-sat** (`/Users/betterclever/projects/clever-sat`, 4,084 lines, untouched; built into
`/tmp/cleverc-apps/sat`): `bin/cleverc exe sat/main.clvr` (the package is found from the entry
file's `package sat` header). Run on every CNF of its benchmark sets (`out/cnf`, `out/cnf2`,
`out/suite`, `out/suite-extra`, `out/emacnf`, `out/bench`) plus 300 of `out/bvcnf`, without and
with a binary LRAT proof, against the same solver built by the Lean `clever`:

```
clever-sat: 360 CNFs x {plain, binary LRAT}: 720 identical runs, 0 differ, 0 timeouts;
verdicts: 216 SAT, 144 UNSAT
```

"identical" = same exit code (10/20), byte-identical stdout (the `v` model lines included) and
a byte-identical LRAT proof file.

**clever-json** (`/Users/betterclever/projects/clever-json`, 4,299 lines in `json/`, SIMD-heavy, untouched;
built into `/tmp/cleverc-apps/json`): `bin/cleverc lib json/json.clvr -o clever_json.c` emits
one C unit plus `clever_json.h`. Receipts in `receipts/app_json.txt`:

- the generated header declares exactly the functions of the committed `dist/clever_json.h`
  (the reference's `clever header`), with the same signatures;
- its own C test driver `tests/c/cj.c`, linked against the cleverc build and against the Lean
  build, gives byte-identical output on all 318 JSONTestSuite files in each of the five modes
  (`validate`, `canon`, `minify`, `roundtrip`, `query`);
- its differential test `tests/difftest.py --n 20000 --seed 1 --san` (run from a mirror under
  `/tmp` whose `out/c/cj` and `out/c/cj-san` are the cleverc builds, -O2 and ASan/UBSan):
  "parse, validate, minify, write equal the model on all 20000 inputs; 802351 values found back
  by JSON Pointer" for both builds.

## 3. Goal 2: differential cases

```sh
scripts/run_cases.sh                                       # receipts/cases_dev.txt
CLEVERC_CORE=$PWD/out/stage2/cleverc-core scripts/run_cases.sh   # receipts/cases_stage2.txt
CHECK_HEAP=1 CFLAGS="-O1 -g -fsanitize=address,undefined -fno-sanitize-recover=undefined" \
  CLEVERC_CORE=$PWD/out/stage2/cleverc-core scripts/run_cases.sh # receipts/cases_asan_stage2.txt
```

Every `tests/cases/NAME.clvr` with a `NAME.expect` (253 now; 248 in v1) is compiled with the
`clever run`-style harness and every `>>> fn args` call is compared byte for byte with the
Lean compiler's expected output (`~ulp N` blocks compare floats within N ulps, as the
reference's `tools/difftest.py` does: `scripts/ulpcmp.py`).

| | v1 | v2 |
|---|---|---|
| PASS (every call identical) | 110 (21,552 calls) | **210 (31,456 calls)** |
| FAIL (compiles, a call differs) | 11 | 14 |
| CFAIL (not compiled) | 127 | 29 |

The same 210 pass with the dev core, the stage2 core, and the stage2 core with every program
under ASan + UBSan with the leak check (no sanitizer report; `clv_heap_used == 0` after every
call that returns).

What moved them (by bucket, cases newly passing): SIMD `Vec` + hw prelude (22), std library
(packages, builtins, float members, ~22), concurrency (12), function types / lambdas (8),
modules and functors (9), recursion measures (4), externs (3), chunk/view generalizations
(10), and many single fixes.

The 14 FAIL, honestly (6 of them fixed since: `adt_rec_nil`, `heap_flow`,
`mem_limit_heap_elem`, `mem_limit_small`, `stack_overflow`, `adt_boundary`; see "Memory
limits and stack checks" in §6):
- run-time aliasing checks (`chk_axioms`, `view_alias`): the trap `overlapping borrows` for
  two overlapping `&mut` views of one buffer is not implemented;
- `derive_show` (user `Show` impls in templates), `macro_fields.gen` (no calls);
- `conc_actors` / `conc_heapmsg`: the sequential schedule runs a spawned task at once, so a task
  that receives before its sender ran sees an empty channel (`trap: unreachable` instead of
  the reference's `deadlock` / value);
- `par_chunks`, `par_capture`: chunk loops whose sources overlap/alias in ways the copy-in/out
  view representation does not reproduce.

The 29 CFAIL: `@derive(Codec)` and `@derive(Hash)` / Json (5), `const fun` evaluation at
compile time for array sizes (`bn254_*`, 2), effects/storage capability classes (`eff_*`, 4),
`unsafe` / `RawPtr` / `resizeUninit` (6), GPU-only forms (`gpu_flt`, `gpu_reduce` use
`par reduce`; `gpu_tile`), `FastF32`, operator overloading and trait constants
(`poly_operator`, `poly_eq_more`, `poly_by`, `poly_trait_*`), `macro_fields`, `view_records`
(`Rec.SIZE`), `diverging` (a diverging intrinsic argument).

## 4. Goal 3: static checking

```sh
scripts/run_errs.sh        # receipts/errs.txt: REJECT name: message | ACCEPT name
```

**318 of the 644 `err_*` cases are rejected** (v1: 310). The numbers are not like for like:
most of v1's rejections were of programs using features v1 could not compile at all
(vectors, lambdas, modules, concurrency, packages…). With those features implemented, the
same checker rejected only 191; the new checks below brought that to 318, and every one of
them is a real rule:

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

None of these rejects any of the 210 passing programs, cleverc's own sources, clever-sat or
clever-json (checked after every change; cleverc checks its own 17k lines with them on every
self-build). What is still accepted (326 cases): par-body allocation rules, task escapes,
effects and capability rules, smart-cast restrictions, trait coherence, `@derive` constraints,
layout attributes, GPU kernel rules, and other single checks; `--verify-with-lean` remains the
way to get the reference's complete checking.

## 5. Goal 4: bootstrap, proofs, WebAssembly, benchmarks

### Bootstrap fixpoint

```sh
scripts/bootstrap.sh       # receipts/bootstrap.sha256
```

Stage 0 (the Lean `clever`) builds `out/stage1/cleverc-core`; stage1 compiles `src/` into
`out/stage2/c` (35 files: one unit per source file, the prelude unit, `clv_shared.h`,
`clv_prelude.h`, `clv_rt.c`, `clv_main.c`) → `out/stage2/cleverc-core`; stage2 does the same →
`out/stage3`.

```
C: out/stage2/c == out/stage3/c (byte-identical)
C hashes identical
f31a9395f65c3915d0333b6c57b52a74950f437dfbd3802983bcd40a48d375d5  out/stage1/cleverc-core   (Lean-built)
f54672958d8530c9b4a5baaf7b592451f46bef1189bf78f31e5d2bc56e06d3e2  out/stage2/cleverc-core
f54672958d8530c9b4a5baaf7b592451f46bef1189bf78f31e5d2bc56e06d3e2  out/stage3/cleverc-core
b8e67c64716514940fe61eb0d5e5a780cfddafc4adab73208d38a471cbd89a5d  (all stage2 C)
b8e67c64716514940fe61eb0d5e5a780cfddafc4adab73208d38a471cbd89a5d  (all stage3 C)
```

The sources also pass the Lean compiler's full `clever check` (types, ownership, moves,
borrows, secrecy, effects) — that is how stage 0 builds them; `scripts/leancheck.sh` runs it.

### Proofs (Lean 4 trust root)

```sh
scripts/prove.sh           # clever check + clever prove src/laws.clvr + --require-noabort
```

16 / 16 laws `proven (clever kernel)` (bit-blasting with LRAT certificates checked by Clever's
kernel; manifest `receipts/cleverc.proofs.json`): the 12 of v1 and

| law | about |
|---|---|
| `space_not_ident` | the manifest reader's blanks are never identifier characters |
| `veclane_unsigned` | vector lanes are unsigned integers of at most 64 bits |
| `anysec_public` | a label is secret exactly when it is not public |
| `sec_labels_disjoint` | the two secrecy labels are distinct bits |

16 `@noabort(strict)` functions (the 13 of v1 and `isSpace`, `vecLaneOk`, `anySec`) pass
`clever c --require-noabort`: no trap site survives optimization in any of them.

### WebAssembly (stretch goal: achieved)

```sh
scripts/wasm_selfhost.sh   # receipts/wasm.txt
node wasm/run.mjs c src/*.clvr -o /tmp/x/cleverc.c          # cleverc in node
```

`wasm/build.sh` compiles the C that cleverc emits for itself (one unit + `clv_rt.c`) with
`clang --target=wasm32 -ffreestanding -nostdlib -mbulk-memory` against `wasm/include`: a
dozen libc functions, a heap of size classes over `memory.grow` standing in for
`runtime/clever_heap.h`, an in-memory file system standing in for `runtime/clever_io.c`
(the JavaScript host puts the sources in and takes the outputs out), and the 128-bit
compiler-rt helpers (there is no compiler-rt for wasm32 here). No WASI libc is needed; the
module imports two functions (`env.host_write`, `env.host_exit`).

```
node v24.14.1, 507479 bytes of wasm
wasm run: 74.3 ms
self: wasm C == native C (1682512 bytes, sha256 205cbba548effeebd9232f9558df163bb366f9db58311242fc54290471654e40)
test programs: 8 / 8 identical C (wasm vs native)
```

That is: cleverc running as WebAssembly in node compiles cleverc's own 17k lines to C in
~74 ms and the C is byte-identical to the native compiler's (so a wasm-built cleverc yields
the same stage2); 8 test programs (vectors, std strings with `import std.*`, lambdas,
functors, `par`, recursive enums, maps, secrecy) give identical C too.

### Benchmarks

```sh
scripts/bench.sh 3        # best of 3, wall clock; receipts/bench.txt
```

Load average at start: 15.3 / 19.4 / 21.2 (Apple M5 Max, 18 cores; v1 ran at 58 / 62 / 84, so
the Lean timings below are lower than v1's on the same work). cleverc is the stage2 core.

| workload | v1 cleverc | v2 cleverc | v2 Lean `clever` | v2 speedup |
|---|---|---|---|---|
| cleverc itself, `.clvr → C` (one unit; 11.7k → 17.1k lines) | 0.063 s | **0.069 s** | 8.81 s | **127×** |
| cleverc itself, `.clvr → C` (split units) | 0.104 s | 0.064 s | — | — |
| cleverc itself, native executable, cold | 1.87 s | **0.85 s** | 19.28 s | **22.6×** |
| cleverc itself, native executable, no-op rebuild | 0.50 s | 0.28 s | (no cache) | — |
| cleverc itself, native executable, 1-line edit | 0.79 s | **0.41 s** | 22.15 s | **54×** |
| the passing test programs, `.clvr → C` (110 in v1, 210 now) | 3.18 s | **4.36 s** | 104.11 s | **24×** |
| clever-sat (4,084 lines), `.clvr → C` | — | **0.031 s** | 1.59 s | **51×** |
| clever-sat, native executable, cold | — | **0.79 s** | 3.59 s | **4.6×** |
| clever-sat, native executable, 1-line edit | — | **0.36 s** | 3.31 s | **9.1×** |
| clever-json (4,299 lines in json/, SIMD), `.clvr → C` | — | **0.069 s** | 0.88 s | **13×** |
| clever-json, `.clvr → .o` (clang -O2) | — | 0.89 s | 1.24 s | 1.4× |
| cleverc as WebAssembly in node, cleverc itself `.clvr → C` | — | 0.107 s (node start included; 74 ms in the module) | — | — |

Notes: "Lean clever" for executables is `clever c F --exe` (it has no object cache); cleverc's
numbers include the driver script, clang at `-O2`, and linking. The 1-line edits change a
string literal (cleverc's lexer; clever-sat's `--version` text in a copy under `out/bench`):
one unit and the link are redone. The clever-json object build is dominated by clang on one
large unit for both compilers (cleverc's C is larger: its export wrappers and lane loops).
The v1 → v2 differences in cleverc's own times come from the quieter machine (no
performance work was done; the core itself is 47% larger).

## 6. Limitations and deviations (honest list)

- **Checking is partial** (§4): cleverc implements the major rules but not the reference's
  complete ownership/effect/secrecy model; programs are meant to also pass the Lean
  `clever check` (`bin/cleverc verify` / `--verify-with-lean`). The secrecy labels of
  lambda parameters and of tuple components outside destructuring are not tracked (false
  negatives only).
- **Concurrency runs one task at a time**: each `spawn`ed task is a thread (its body a clang
  block), but exactly one task runs at any moment (a baton handed over at `send` / `receive`
  / `await` / scope ends that must wait); a spawned task runs first until it blocks or ends,
  then its parent. Channels have their capacity, and a program whose tasks are all blocked
  traps `deadlock` as the reference does. `par` / `par for` remain sequential. A task's
  `var` captures are pointers into its parent's frame (a `var` declared inside a loop of the
  scope and borrowed by a task that outlives the iteration would dangle; the reference's
  task-escape rules are not all checked).
- **Views** of buffers passed as `&mut` (and record views `X.records<R>(o, n)`, decoded from
  and encoded back to their packed bytes) are copied in and out around the call; two range
  views of one buffer borrowed by one call (one `&mut`) get the reference's run-time
  `overlapping borrows` check, on their byte ranges. This is also why the cleverc build of
  clever-json is slower than the Lean one in its pointer-heavy query loop: every export call
  copies its buffers (1,551 s for the 20,000-input difftest, which is dominated by 802k JSON
  Pointer lookups that each copy the tape).
- **Lambdas use clang blocks** (`-fblocks`): stored closures are heap blocks outside
  `clv_heap_used` accounting; capturing a heap value in a stored closure does not take a
  reference count. cleverc's own sources use no lambdas, so the bootstrap and the wasm build do
  not need blocks.
- **Memory limits and stack checks** (implemented after v2): `@limits(heap = ..)` (default
  64 MiB) sets the limit of runtime/clever_heap.h's accounting (cost(s) = alignUp(s, 16) + 16
  per block; `out of memory` at the allocation that crosses it; the harness lifts the limit
  to print results, as `clever run` prints outside the program's heap). Buffers follow
  Flow/Heap.lean's rules (`alloc` / `reserve`: growth to max(need, 2 cap, ceil(32 / esz)), a
  copy for uniqueness keeps the capacity, `withCapacity`, `toBuf` copies), literals are
  immortal static blocks, records / tuples / enums / `Result` have the reference's layout (so
  element sizes agree), and an owned heap local passed by value, bound by `val` or assigned
  is moved (cleared), not shared, so a callee sees a unique block. Recursive enums keep one
  cell per value (the reference keeps values inline and boxes only recursive fields): their
  cells are outside the accounting, and each boxed field holding a variant with a payload is
  charged the reference's cell (32 + the enum's reference size) from the construction of its
  holder to the holder's free. Recursive functions (cycles of the call graph) check the stack
  at entry (the reference's `stackPrelude`: the frame address against the thread's stack
  bounds plus a reserve), else `stack overflow`. Remaining differences: a value moved into a
  record constructor, `push` or a method argument is still shared until its local's scope
  ends; a boxed field of an `Option<E>` / record type mentioning the enum is not charged;
  `Map` / `Set` are sorted buffers (the reference's are hash tables).
- **Not implemented**: `@derive(Codec / Hash / Json / Show)`, compile-time evaluation of
  `const fun` for array sizes, `unsafe` / `RawPtr`, effect/storage capability classes,
  operator overloading, trait constants, `par reduce`, `FastF32`, GPU tiles.
- **Packages**: no content hashes, `[override]`, isolation of conflicting versions, lock
  files, or the store (`clever fetch`); dependencies are `path` entries.
- **ABI**: programs use natural C structs (not the reference's byte layout); `cleverc lib`
  wraps exports in the reference's (pointer, length) ABI by copying buffers in and out.
- cleverc remains one package (`cleverc`) instead of `cleverc.lex` / `cleverc.parse` / …:
  package resolution works now, but splitting the compiler's own sources was not done.

Receipts in `receipts/`: `bootstrap.sha256`, `cleverc.proofs.json`, `bench.txt`,
`cases_dev.txt`, `cases_stage2.txt`, `cases_asan_stage2.txt`, `errs.txt`, `app_sat.txt`,
`app_json.txt`, `wasm.txt`.
