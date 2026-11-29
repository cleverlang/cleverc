# clever-nat factsElim: a needed bounds check removed (Track A f4ae3db / baf98fd)

`repro.clvr` (and the NatIR cleverc's direct backend makes of it, `repro.natir`): a function with
`requires b <= a.len && 9u64 <= a.len - b` that reads and writes `a[b + 0] .. a[b + 8]`.

    NAT_RT=rt/natrt.clvr bin/clever-nat compile-ir repro.natir -o r -O2 && ./r t 3
      -> trap: index out of bounds          (wrong)
    ... -O0                                  -> 969452812557 (right; the C backend agrees)
    ... -O2 --passes 4294965247 (no factsElim, bit 2048)  -> 969452812557
    ... -O2 with simplify (bit 2) or gvn (bit 4) off      -> 969452812557

Only the 9th access (index b + 8, exactly at the bound the fact gives) fails; 1..8 accesses are
fine. `bin/cleverc --backend=nat` passes `--passes 4294965247` until this is fixed.
