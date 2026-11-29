#!/bin/sh
# Zero-clang self-host of cleverc through the direct native backend (src/emit_nat_direct.clvr
# -> NatIR -> clever-nat compile-ir + rt/natrt.clvr).
#   stage1: the dev core (out/dev/cleverc-core) lowers cleverc's sources to c1.natir
#   stage2: clever-nat compiles c1.natir; stage2 lowers the sources to c2.natir
#   stage3: clever-nat compiles c2.natir; stage3 lowers the sources to c3.natir
# Passes when c1 == c2 == c3 and stage2 == stage3 (SHA-256). Every step after stage1 runs with
# PATH starting with a directory of failing `clang`, `cc`, `gcc`, `ld` stubs (then /bin:/usr/bin for
# chmod and friends): any attempt to reach a C toolchain exits 99 and fails the run.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
CN=${CLEVER_NAT:-/Users/betterclever/projects/clever-nat/bin/clever-nat}
NRT=${NAT_RT:-$(dirname "$CN")/../rt/natrt.clvr}
O=$ROOT/out/selfhost_nat_direct
rm -rf "$O"; mkdir -p "$O/guard"
for t in clang clang++ cc gcc ld ld64 lld; do
  printf '#!/bin/sh\necho "guard: %s called" >&2\nexit 99\n' "$t" > "$O/guard/$t"
  chmod +x "$O/guard/$t"
done
R=${ROOT#/}
files=""; for f in "$ROOT"/src/*.clvr; do files="$files $R/src/${f##*/}"; done
lower() { # lower BIN OUT
  (cd / && env -i PATH="$O/guard:/bin:/usr/bin" HOME="$HOME" "$1" nat $files -o "${2#/}")
}
compile() { # compile NATIR BIN
  env -i PATH="$O/guard:/bin:/usr/bin" HOME="$HOME" NAT_RT="$NRT" "$CN" compile-ir "$1" -o "$2" --passes "${CLEVERC_NAT_PASSES:-4294964223}"
}
t0=$(date +%s)
lower "$ROOT/out/dev/cleverc-core" "$O/c1.natir"
[ ! -e "$O/c1.natir.unsup" ] || { echo "unsupported constructs:"; cat "$O/c1.natir.unsup"; exit 1; }
compile "$O/c1.natir" "$O/stage2"
lower "$O/stage2" "$O/c2.natir"
compile "$O/c2.natir" "$O/stage3"
lower "$O/stage3" "$O/c3.natir"
t1=$(date +%s)
cd "$O"
shasum -a 256 c1.natir c2.natir c3.natir stage2 stage3 | tee sha256.txt
a=$(shasum -a 256 stage2 | cut -d' ' -f1); b=$(shasum -a 256 stage3 | cut -d' ' -f1)
n1=$(shasum -a 256 c1.natir | cut -d' ' -f1); n2=$(shasum -a 256 c2.natir | cut -d' ' -f1); n3=$(shasum -a 256 c3.natir | cut -d' ' -f1)
echo "seconds: $((t1 - t0))"
if [ "$a" = "$b" ] && [ "$n1" = "$n2" ] && [ "$n2" = "$n3" ]; then
  echo "SELFHOST-NAT-DIRECT: PASS (stage2 == stage3, c1 == c2 == c3, zero clang)"
else
  echo "SELFHOST-NAT-DIRECT: FAIL"; exit 1
fi
