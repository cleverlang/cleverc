# clever-nat SLP vectorizer: vector ops the AArch64 instruction selection lacks

`vec_ops.natir` (cleverc direct backend output for tests/cases/vec_ops.clvr): function `f12_sha3`
rotates U64 lanes lane by lane (shl / lshr / or on i64). With the SLP vectorizer on (pass mask bit
1024), `compile-ir -O2` fails: `instruction selection failed (code 4) in f12_sha3`
(isel_a64b.clvr: no AArch64 op for the vector shift it formed). With `--passes` lacking 1024 it
compiles and runs correctly. bin/cleverc passes `--passes 4294964223` (no SLP, no factsElim).
