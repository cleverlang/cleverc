# cleverc

A self-hosted CleverLang compiler written in pure CleverLang (`src/*.clvr`, one package
`cleverc`, no `unsafe`, no `extern`). It compiles CleverLang to C11 that links against
CleverLang's own runtime (`runtime/clever_heap.h`, `runtime/clever_io.c`) and is built
with clang.

See [CLEVERC_READY.md](CLEVERC_READY.md) for the status report: supported language,
test pass rates, bootstrap hashes, proofs, benchmarks and limitations.

```sh
./build0.sh                          # stage 0: the Lean `clever` builds out/stage1/cleverc-core
bin/cleverc exe hello.clvr -o hello  # a native executable of main(io: Io)
bin/cleverc build src/*.clvr -o cc   # split units, parallel clang, content-addressed .o cache
scripts/bootstrap.sh                 # stage1 -> stage2 -> stage3, fixpoint check
scripts/run_cases.sh                 # differential tests against tests/cases/*.expect
scripts/prove.sh                     # cleverc's own laws and @noabort proofs (Lean trust root)
scripts/bench.sh                     # cleverc vs Lean clever
```

Layout of `src/`: `lex` (lexer), `syms`/`ctx` (interner, arenas), `ast`/`parse` (parser),
`types`/`layout`/`helpers` (types, C layout, per-type helpers), `em`/`emit_*` (check+emit),
`emit_fn` (instances, entry points), `rt` (C runtime text), `laws` (proofs), `main` (CLI).
