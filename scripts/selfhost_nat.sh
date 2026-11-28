#!/bin/sh
# Zero-clang self-hosting through the native backend:
#   stage1   the given core (default out/dev/cleverc-core) emits cleverc as NatIR (c1.natir)
#   stage2   clever-nat compiles it: out/selfnat/stage2 (no clang, no LLVM)
#   stage2 emits cleverc as NatIR (c2.natir); clever-nat compiles it: out/selfnat/stage3
#   stage3 emits c3.natir.  Fixpoint: c1 == c2 == c3 and stage2 == stage3 (SHA-256).
# clever-nat's own `compile-ir` compiles the NatIR. A PATH without clang/cc/ld (a shim that logs
# and fails) guards the native stages.
#   scripts/selfhost_nat.sh [CORE] [-O0|-O1|-O2]
set -e
here=$(cd "$(dirname "$0")/.." && pwd -P)
core=${1:-$here/out/dev/cleverc-core}
opt=${2:--O2}
out=${SELFNAT_OUT:-$here/out/selfnat}
mkdir -p "$out" "$out/noclang"
for t in clang clang++ cc gcc ld as lld ld64.lld; do
  printf '#!/bin/sh\necho "FORBIDDEN: %s $*" >> %s/noclang/calls.log\nexit 99\n' "$t" "$out" > "$out/noclang/$t"
  chmod +x "$out/noclang/$t"
done
: > "$out/noclang/calls.log"
R=${here#/}
srcs=""; for f in "$here"/src/*.clvr; do srcs="$srcs ${f#/}"; done
CNAT=${CLEVER_NAT:-/Users/betterclever/projects/clever-nat/bin/clever-nat}
[ -f "$here/out/nat-rt.clvr" ] || "$here/scripts/nat_rt.sh"
natc() { PATH="$out/noclang:/usr/bin:/bin" CC=false NAT_RT="$here/out/nat-rt.clvr" "$CNAT" compile-ir "$1" -o "$2" $opt && chmod +x "$2"; }
emit() { (cd / && PATH="$out/noclang:/usr/bin:/bin" "$1" nat $srcs -o "${out#/}/$2"); }
t0=$(date +%s)
emit "$core" c1.natir
natc "$out/c1.natir" "$out/stage2"
t1=$(date +%s)
emit "$out/stage2" c2.natir
natc "$out/c2.natir" "$out/stage3"
emit "$out/stage3" c3.natir
t2=$(date +%s)
cd "$out"
shasum -a 256 c1.natir c2.natir c3.natir stage2 stage3
cmp c1.natir c2.natir && cmp c2.natir c3.natir && echo "NatIR fixpoint: c1 == c2 == c3"
cmp stage2 stage3 && echo "binary fixpoint: stage2 == stage3 ($opt, $(wc -c < stage2 | tr -d ' ') bytes)"
if [ -s noclang/calls.log ]; then echo "clang/linker WAS invoked:"; cat noclang/calls.log; exit 1; fi
echo "zero clang / cc / ld invocations in the native stages (guard log empty)"
echo "time: stage1->stage2 $((t1 - t0)) s, stage2->stage3 (+check) $((t2 - t1)) s"
