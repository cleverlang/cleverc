# clever-nat -O2 SCCP: wrong code (clever-nat main 5a94fba)

`repro.natir` (cleverc direct backend output of `repro.clvr`, std Deque growth):

    compile-ir repro.natir -O0                   -> w 2 = 7, w 5 = 402030 (right; the C backend agrees)
    compile-ir repro.natir --passes 4294967294   -> right (everything but SCCP, mask bit 1)
    compile-ir repro.natir -O2                   -> trap: index out of bounds

This turns tests/cases/std_heap_deque (passing at 7e3f16d with SCCP on but factsElim / SLP
off) into a failure. Not yet proven whether SCCP is wrong or relies on an assumption the
NatIR breaks; reported to Track A.
