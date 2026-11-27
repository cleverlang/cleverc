# cleverc — status report

`cleverc` is a self-hosted CleverLang compiler written in pure CleverLang: 11,658 lines in
21 files of `src/` (one package `cleverc`; 0 `unsafe`, 0 `extern`). It compiles CleverLang to
C11 that links against CleverLang's own runtime (`runtime/clever_heap.h`,
`runtime/clever_io.c`) and is built with clang. All numbers below were measured on an
Apple M5 Max (18 cores) on 2026-11-28; reproduction commands are given with each section.

Summary:

| | result |
|---|---|
| Bootstrap fixpoint (stage1 → stage2 → stage3) | stage2 C == stage3 C byte for byte; stage2 binary == stage3 binary |
| Differential tests vs the Lean compiler's `.expect` outputs | **110 / 248** runnable cases pass (21,552 calls), identical results with the stage2 (self-built) compiler |
| Same 110 cases under ASan + UBSan | 0 sanitizer reports, `clv_heap_used == 0` after every call that returns |
| Parser | 882 / 892 files of `tests/cases` parse (246 / 248 runnable ones) |
| Proofs about cleverc's own code (Lean 4 trust root) | 12 / 12 `law`s proven by the Clever kernel; 13 `@noabort(strict)` functions pass `--require-noabort` |
| Speed (cleverc compiling itself, .clvr → C) | ~0.07 s vs ~14 s for the Lean `clever` (≈200×) |

## 1. Architecture

```
src/lex.clvr      lexer: flat token arena (kind/start/end/value), 128-bit integer literals,
                  byte strings, string templates lexed inline, attributes, `proof by` blocks
src/ctx.clvr      Ctx: every front-end arena (source, interner, tokens, AST, lists) as Buf<U32>
src/syms.clvr     pre-interned keywords and builtin names (fixed symbol ids)
src/parse.clvr    recursive-descent + precedence-climbing parser (the grammar of
                  Clever/Syntax/Parser.lean, Kotlin-style newline rules) into a flat AST:
                  node = kind + 6 U32 operands; child lists are (length, items) runs in `lst`
src/types.clvr    interned type table (scalars have fixed ids; composites interned by key)
src/layout.clvr   resolving type expressions, generic substitution, C struct layout,
                  heap-ness, boxing of recursive enums
src/helpers.clvr  per-type C helpers on demand: dup/drop (refcounts), ==, rendering, parsing
src/em.clvr       Em: checker/emitter state, declaration tables (symbol-indexed arrays)
src/emit_*.clvr   one-pass check + emit per monomorphized function instance (expressions,
                  statements, places, calls, methods, maps); a worklist of instances
src/emit_fn.clvr  instances, executable entry, the `clever run`-style test harness entry
src/rt.clvr       the C runtime text written next to every program (clv_prelude.h, clv_rt.c)
src/laws.clvr     laws about cleverc's own helpers (proven by the Lean trust root)
src/main.clvr     command line: lex | parse | check | c | split | harness
bin/cleverc       driver: path handling (the Fs capability is confined to the working
                  directory, so the core runs from `/`), clang, parallel split builds,
                  content-addressed .o cache, Lean-bridge commands
```

Design choices:

- **Flat arenas.** Tokens, AST nodes, lists, types, type lists, symbols are `Buf<U32>`/`Buf<U8>`
  tables indexed by `U32` ids; a symbol is an id into an open-addressed interner (FNV-1a).
  Declarations are found through symbol-indexed arrays (`symFun[sym]`, `symData[sym]`, …).
  Generic types and instances are interned through key symbols.
- **One pass per instance.** Generic functions and types are monomorphized; each instance
  is type-checked and emitted in one walk with expected-type propagation (integer literals
  take the expected type), smart casts (`is`, `!= null`, diverging branches), and a quiet
  re-check where a type must be known before emitting (e.g. an untyped `if` value).
- **C representation.** Records are C structs passed by value; enums are tagged unions
  (recursive enums are boxed refcounted blocks); `T?` / `Result` / tuples / arrays are structs;
  `Buf<T>`, `Bytes`, `String`, `Map`, `Set` are refcounted copy-on-write `clv_buf *` with the
  reference compiler's 32-byte header shape. Heap values are reference counted: a copy of a
  place is a `dup`, every local owning heap memory has `__attribute__((cleanup))`, so drops
  happen on every exit path (returns, breaks, `?`, `?:`) — balanced to `clv_heap_used == 0`.
  Expressions with control flow use GNU statement expressions; operands that both have
  effects are evaluated left to right through temporaries.
- **Checked semantics.** `+ - * / % << >>` trap like the reference (`overflow`,
  `division by zero`, `shift amount out of range`, `index out of bounds`,
  `unwrapped an empty value`, `precondition failed`, `loop measure did not decrease`,
  `invalid value at a boundary`); `+% -% *%` wrap; conversions `toX` / `checkedX` trap when the
  value does not fit, `truncX` wraps; floats are IEEE (no contraction: `-ffp-contract=off`)
  with NaN canonicalised in `toBits` and rendering.
- **Runtime.** The emitted C uses the reference runtime: allocation through
  `clv_hrealloc`/`clv_hfree` of `clever_heap.h` (so `clv_heap_used` is the same accounting),
  and the capability host `clever_io.c` (`Io`, `Out`, `In`, `Fs`, `Args`, `Clock`, `Rng`).
- **Recursion.** The reference compiler (main @ `7db9a290`) requires a measure on every
  recursive group even for `partial fun`s, so cleverc's recursive functions thread a depth
  argument `d` with `decreases (d)` (depth 100000; never reached in practice).

### Supported language (what cleverc compiles)

Declarations: `package`, `import` (parsed), `const`, `data` (incl. defaults, `private` fields,
member bodies, generic records), `value class` (with `requires` invariants checked on
construction, `copy` and harness inputs), `enum` (unit/payload variants, field defaults,
explicit discriminants, repr types, generic enums, recursive enums), `fun` (block/expression
bodies, `&`/`&mut`/owned params, default arguments that refer to earlier parameters, named
arguments, generics `<T: Bound>` with inference from arguments / receiver / expected type,
explicit type arguments, member functions `fun T.m(this|&this|&mut this)`, members inside
`data`/`enum` bodies with implicit field access, `requires` checked at entry), `trait` +
`impl` (members, trait default methods, static `T.m()` and `V.m()` on type parameters),
`law` (parsed and skipped; proven by the Lean side), attributes (skipped).

Types: `Bool`, `U8`…`U128`, `I8`…`I128`, `F32`, `F64`, `Unit`, `Array<T, N>`, `Buf<T>`,
`Slice<T>` (as a buffer view; arrays convert to read-only slices), `Bytes`, `String`,
`T?`/`Option<T>`, `Result<T, E>`, tuples, `Map<K, V>`, `Set<K>` (sorted, ordered iteration),
`Secret<T>` (values of `T`; `declassify`/`classify`), capabilities of `Io`.

Statements/expressions: `val`/`var` (with annotations), assignment incl. compound and
`a[i]`/`r.f`/`(*this)` targets, `if`/`else`, `when` with and without subject (enum, `is`,
`null`, literal, constant patterns; several patterns per arm), `while` with `decreases`
(checked), `for (i in a until b)`, `for (x in buf|array|set)`, `for ((k, v) in map[.range])`,
chunk loops `[par|par(gpu)] for (i, c in X.chunksExact(N), x in Y.elements())` (sequential),
`break`, `return`, blocks as values, `?:` (with `return`/`break`), `?`, `!!`, `?.`, `is`/`!is`,
`copy(..)`, `share()`, string templates (`$x`, `${e}`), byte strings, `x"..."`, array literals
and `[e; N]`, tuples and `val (a, b) = ..`, `Some`/`Ok`/`Err`/`null`/`None`, structural `==`
and ordering (`<` on records, enums, tuples, arrays, options), intrinsics `mulHi`,
`mulWide`, `addCarry`, `subBorrow`, `rotl`, `rotr`, `clz`, `ctz`, `popcnt`, `select`,
`uabs`, `likely`/`unlikely`, conversions, buffer methods (`push`, `pop`, `append`, `sub`,
`get`, `first`, `last`, `clear`, `truncate`, `swap`, `fill`, `resize`, `insert`, `removeAt`,
`swapRemove`, `makeUnique`, `isUtf8`, `compareTo`, `load/get/store/push{Le,Be}{16,32,64,128}`),
`Map`/`Set` (`set`, `add`, `get`, `contains`, `remove`, `first`, `last`, `clear`, `len`,
`isEmpty`, `update(k) { v -> .. }`, `range`), `String.fromUtf8` (validating), `Bytes.zeros`,
float `sqrt`/`abs`/`fma`/`toBits`/`fromBits`, capability members (`out.println/write/printU64`,
`inp.readByte/read`, `fs.open/read/write/close/size/isDir/mkdir/remove/entry`,
`clock.now`, `rng.nextU64`, `args.len/bytes/env`).

## 2. Bootstrap fixpoint

```sh
scripts/bootstrap.sh
```

- Stage 0: the Lean `clever` (`/Users/betterclever/projects/cleverlang`, main @ `7db9a290`)
  compiles `src/*.clvr` → `out/stage1/cleverc-core`.
- Stage 1: `out/stage1/cleverc-core split src/*.clvr` → `out/stage2/c/` (26 files: one unit per
  source file, `clv_shared.h`, `clv_prelude.h`, `clv_rt.c`, `clv_main.c`), clang in parallel
  → `out/stage2/cleverc-core`.
- Stage 2: `out/stage2/cleverc-core` does the same → `out/stage3/c/`, `out/stage3/cleverc-core`.

Receipt (commit with this report):

```
C: out/stage2/c == out/stage3/c (byte-identical)       (diff -ru: empty)
C hashes identical                                       (per-file sha256 lists equal)
12c4f81111e3ed652aa9947d258ae91c76adf606ae0135d607112b6836f23057  out/stage1/cleverc-core   (Lean-built)
3a8a8e64fb928a1423efc0e953eb411f48d83879ee07cfde6d2ca2afb7ad665f  out/stage2/cleverc-core
3a8a8e64fb928a1423efc0e953eb411f48d83879ee07cfde6d2ca2afb7ad665f  out/stage3/cleverc-core
fe7fa22c1f796b4ff2b0b99662fbfc530384ba0dfc6bfe0fc6414836dbc071de  (all stage2 C)
fe7fa22c1f796b4ff2b0b99662fbfc530384ba0dfc6bfe0fc6414836dbc071de  (all stage3 C)
```

The stage1 binary differs (it is the Lean compiler's C), but the C *it* emits equals the C the
stage2 binary emits, and stage2/stage3 binaries are bit-identical.

Under ASan + UBSan: the stage2 compiler built with
`-fsanitize=address,undefined -fno-sanitize-recover=undefined` compiles all of `src/` with no
report, the same output C, and `clv_heap_used=0` at exit (`CLEVERC_HEAP_REPORT=1`). The runtime
disables its slab allocator under ASan, so every block is visible to ASan. (macOS has no
LeakSanitizer; `clv_heap_used == 0` is the leak check.)

## 3. Differential tests

```sh
scripts/run_cases.sh                                   # stage1 core
CLEVERC_CORE=$PWD/out/stage2/cleverc-core scripts/run_cases.sh   # stage2 core
CHECK_HEAP=1 CFLAGS="-O1 -g -fsanitize=address,undefined -fno-sanitize-recover=undefined" \
  CLEVERC_CORE=$PWD/out/stage2/cleverc-core scripts/run_cases.sh   # sanitizers + leaks
```

For every `tests/cases/NAME.clvr` with a `NAME.expect` (248 files; these are the Lean
compiler's `clever run` outputs, checked by its own test suite), cleverc builds a test harness
(`cleverc harness`: `prog fn args…` parses arguments in `clever run` syntax — integers, Bool,
floats as `f32:0x…`, arrays, buffers, records, enums, options, tuples — calls the function,
prints the result as `clever run` renders it, then each `&mut` parameter as `name = value`; a
trap prints `trap: <reason>`), runs every `>>> fn args` line, and compares stdout byte for byte.

Results (stage1 and stage2 cores give identical results):

| | cases |
|---|---|
| PASS (every call identical) | **110** (21,552 calls) |
| FAIL (compiles, some call differs) | 11 |
| CFAIL (cleverc rejects / cannot compile) | 127 |

The 110 passing cases: adt_copy adt_enum adt_ext adt_heap_fields adt_heap_opt
adt_narrow_logic adt_option adt_rec_deep adt_rec_eq_optional adt_rec_expr adt_rec_laws
adt_rec_list adt_rec_tree adt_result adt_sugar adt_tagwidth adt_value adt_vc_facts
arith_checked arith_wrap arrays bindings bitcount bitwise borrows buf_make_unique
bytes_eq_words calls casts chk_loops chk_paths comments compare cond_temp_drop consts control
data_scaled derive_eq_lawful divrem eff_infer eff_partial eff_partial_heap evalorder
flt_arith_32 flt_arith_64 flt_conv flt_i32_signed gen_trait_sub gpu_control gpu_elements
gpu_flt_arith gpu_signed gpu_traps gpu_u128 heap_append_value heap_elem_deep heap_elem_map
heap_field_write heap_map heap_map_bytes heap_map_edges heap_map_laws heap_map_prefix_edges
heap_map_tree heap_map_update heap_self_copy inl_basic intrinsics kernel_invariants
kernel_scripts lanes_basic lanes_dep laws layout_hints lean_names_order literals logic
loop_break loop_buf_len loop_hints loop_inv_cond_assign loop_while loops narrow opt_mutants
optimizer par_exact poly_defaults poly_eq_values poly_generic_adt poly_generic_data
poly_generic_fun poly_trait rec_mut_fields records returns sec_basic sgn_arith_128
sgn_arith_16 sgn_arith_32 sgn_arith_64 sgn_arith_8 sgn_conv sgn_misc shifts tup_basic
tup_values unary view_readfirst wasm_speculation.

The 11 FAIL cases, all honest semantic gaps:
- `out of memory` traps at the reference's exact heap limits (`adt_rec_nil`, `heap_flow`,
  `mem_limit_heap_elem`, `mem_limit_small`): cleverc does not implement `@limits(heap = ..)`,
  and its buffer growth policy differs from the reference's, so the allocation that crosses a
  limit differs.
- `recursion measure did not decrease` (`musttail_cycle`, `poly_generic_rec`,
  `poly_rec_measure`): function `decreases` measures are not checked (loop measures are).
- `adt_boundary` (1 call: a value-class invariant nested inside a harness argument),
  `derive_show` (user `Show` impls used by string templates), `gpu_fast` (`FastF32`),
  `macro_fields.gen` (a generated file with no calls).

The 127 CFAIL cases by first missing feature: the standard library `lib/std` (`std_*`, 16:
cleverc has no `import` resolution of other packages), SIMD `Vec<T, N>` (`vec_*`, `hw_*`, ~17),
concurrency (`scope`/`spawn`/actors/`Locked`/`Atomic`, ~12), modules/functors
(`module`/`instance`, ~10), lambdas / function-typed parameters (~8), GPU-only intrinsics
(`dp4a`, `f16ToF32`, warp/tile ops, ~8), `extern`/`unsafe`/raw pointers (~6),
`@derive(Codec)` and other derives (~4), cap classes/effects (~5), operator overloading,
mutable slice views (`b.sub(..)` passed as `&mut`), chunk loops over arrays, and smaller
builtins.

Compile errors: cleverc rejects 310 of the 644 `err_*` cases, but it does **not** implement the
reference's ownership/move checker, borrow-exclusivity checker, secrecy checker, effect
checker or exhaustiveness checking. cleverc is meant to compile programs that the Lean
`clever check` accepts; `--verify-with-lean` (below) makes that a build step.

Parser: 882 of 892 `tests/cases` files parse; of the 248 runnable ones 246 (the other two use
`par reduce` expressions); the 8 other failures are files that are syntax errors on purpose.

## 4. Formal side (Lean 4 trust root)

```sh
scripts/prove.sh          # clever check + clever prove src/laws.clvr + --require-noabort
```

Laws in cleverc's own source (`src/laws.clvr`), each `proof by bv`, all
`proven (clever kernel)` by `clever prove` (bit-blasting with an LRAT certificate checked by
Clever's kernel); the manifest is `receipts/cleverc.proofs.json`:

| law | about |
|---|---|
| `digit_is_ident_char` | the lexer: digits continue identifiers |
| `digit_not_ident_start` | numbers and names never overlap |
| `hexval_range` | `hexVal` is a digit value < 16 or the sentinel 99 |
| `hexval_decimal` | `hexVal` of a decimal digit is its value |
| `quote_not_ident` | literal/template delimiters are not identifier characters |
| `binprec_bounded` | operator precedences are 0..10 |
| `assignop_binary` | every compound assignment names a binary operator |
| `int_signed_or_unsigned` | integer types = signed ∪ unsigned |
| `signed_unsigned_disjoint` | no type is both |
| `intbits_width` | integer types have 8..128 bits, others none |
| `suftype_int` | literal suffixes name integer types |
| `arith_compare_disjoint` | arithmetic and comparison operators are disjoint |

`@noabort(strict)` on 13 functions (`isDigit`, `isIdentStart`, `isIdentChar`, `hexVal`,
`intBits`, `isIntTy`, `isSignedTy`, `isUnsignedTy`, `sufType`, `binPrec`, `assignOp`,
`isArith`, `isCompare`): `clever c src/main.clvr --require-noabort` succeeds, i.e. no trap
site survives optimization in any of them. The whole package also passes `clever check`
(types, ownership, moves, secrecy, effects) — that is how stage 0 builds it.

Lean bridge for user programs (the trust root stays the Lean 4 `clever`, per DESIGN §2.2):

```sh
bin/cleverc prove F.clvr [-o F.proofs.json]     # = clever prove
bin/cleverc verify F.clvr                       # clever check + clever prove +
                                                # clever c --require-noabort --tv=strict
bin/cleverc exe F.clvr -o prog --verify-with-lean   # verify, then the native cleverc build
```

Honest scope: the translation validation (`--tv=strict`) validates the *Lean* compiler's own
pipeline for that program; cleverc's emitted C is not translation-validated. What cleverc adds
is speed; soundness claims (laws, no-abort, ownership, secrecy) come from the Lean checks that
`verify` / `--verify-with-lean` run. There is no `--emit-ir`: cleverc has no IR — it emits C
directly from the checked AST.

## 5. Benchmarks (cleverc stage2 vs Lean `clever`)

```sh
scripts/bench.sh 3        # best of 3, wall clock; receipts/bench.txt
```

Load average at start: 58.2 / 62.1 / 83.9 (Apple M5 Max, 18 cores).

| workload | cleverc | Lean `clever` | speedup |
|---|---|---|---|
| cleverc itself, `.clvr → C` (one unit, 11.7k lines) | **0.063 s** | 13.53 s | **215×** |
| cleverc itself, `.clvr → C` (split units) | 0.104 s | — | — |
| cleverc itself, native executable, cold (empty .o cache) | **1.87 s** | 33.86 s | **18×** |
| cleverc itself, native executable, no-op rebuild | **0.50 s** | (no cache) | — |
| cleverc itself, native executable, 1-line code edit | **0.79 s** | 32.80 s | **41×** |
| the 110 passing test programs, `.clvr → C` | **3.18 s** | 71.32 s | **22×** |

Notes: the machine was shared with other heavy jobs during these runs (load average shown);
both compilers ran under the same conditions. "Lean clever" for executables is
`clever c src/main.clvr --exe` (it has no object cache). cleverc's numbers include the driver
script, clang at `-O2`, and linking; its `.clvr → C` step alone is ~70 ms for its own 11.7k
lines (about 10 ms for a test file). The 1-line edit changes a string literal in
`src/lex.clvr`: one unit (and the link) is redone.

## 6. Limitations and deviations (honest list)

- **Not a complete checker**: no ownership/move/borrow-exclusivity, secrecy, effect or
  exhaustiveness checking, no overflow-free proofs; use `verify` / `--verify-with-lean`.
- **Language gaps**: see §3 (std library imports and other packages, SIMD `Vec`,
  concurrency, modules/functors, lambdas beyond `Map.update`, `extern`/`unsafe`, `@derive`
  codecs, operator overloading, mutable slice views, `par reduce`, `FastF32`,
  heap limits, function `decreases` checks). `import` is parsed but only a single package
  is compiled (all its files).
- **Packages**: cleverc is one package (`cleverc`, 21 flat files) instead of the
  `cleverc.lex`/`cleverc.parse`/… packages of the plan, because cleverc does not resolve
  cross-package imports; the split-unit build still gives one C unit per source file.
- **No process spawning**: CleverLang's capabilities have no process API, so the pure core
  emits C and `bin/cleverc` (a POSIX shell script) runs clang, in parallel, with a
  content-addressed `.o` cache (`$CLEVERC_CACHE`, default `~/.cache/cleverc`). Also, the `Fs`
  capability is confined to the working directory and does not follow symbolic links, so the
  driver runs the core from `/` with physical, root-relative paths.
- **C representation differs from the Lean backend's ABI** (natural C structs instead of
  byte layouts); programs are self-contained executables, not ABI-compatible libraries.
  Heap values are reference-counted at every copy (the reference moves instead), so results
  are identical but allocation counts and heap-limit behaviour are not.
- **Memory traps**: without `@limits`, the heap limit is 4 GiB (the reference default is
  64 MiB); exceeding it is a hard `__builtin_trap` from `clever_heap.h`.
- **Recursion measure in cleverc's own source**: see §1 (depth parameter `d`), a workaround
  for the reference compiler's handling of `partial fun` recursion.
- `Slice<T>` is a buffer: arrays passed to `&Slice` parameters are copied into a temporary
  buffer (fine for reads; `&mut` views of arrays and of `b.sub(..)` are not supported).

Receipts in `receipts/`: `bootstrap.sha256`, `cleverc.proofs.json`, `bench.txt`, `cases_stage1.txt`, `cases_stage2.txt`, `cases_asan_stage2.txt`.
