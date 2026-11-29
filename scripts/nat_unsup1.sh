#!/bin/sh
# What the direct native emitter does not lower in one source file (counted).
#   scripts/nat_unsup1.sh FILE.clvr
here=$(cd "$(dirname "$0")/.." && pwd -P)
RT=${CLEVER_RUNTIME:-/Users/betterclever/projects/cleverlang/runtime}
std=$(cd "$(dirname "$RT")/lib/std" 2>/dev/null && pwd -P | sed 's|^/||')
pre=$(cd "$(dirname "$RT")/Clever/Prelude" 2>/dev/null && pwd -P | sed 's|^/||')
f=$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")
t=$here/out/nat_unsup1; rm -rf "$t"; mkdir -p "$t"
(cd / && "$here/out/dev/cleverc-core" nat-harness --std "$std" --prelude "$pre" "${f#/}" -o "${t#/}/x.natir" >/dev/null 2>&1)
[ -f "$t/x.natir.unsup" ] && sort "$t/x.natir.unsup" | uniq -c | sort -rn
rm -rf "$t"
