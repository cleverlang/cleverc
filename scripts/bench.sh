#!/bin/sh
# cleverc vs the Lean 4 `clever` on this machine. Wall-clock seconds, best of N runs.
#   scripts/bench.sh [N]        (default 3)   results also in out/bench.txt
set -e
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here"
N=${1:-3}
CLEVER=${CLEVER:-/Users/betterclever/projects/cleverlang/.lake/build/bin/clever}
export PATH="$PATH:$HOME/.elan/toolchains/leanprover--lean4---v4.34.0/bin"
CORE=$here/out/stage2/cleverc-core
B=$here/out/bench; rm -rf "$B"; mkdir -p "$B"
now() { perl -MTime::HiRes=time -e 'printf "%.4f\n", time'; }
best() { # best wall time of N runs of "$@"
  b=999999
  i=0
  while [ $i -lt $N ]; do
    t0=$(now); "$@" > /dev/null 2>&1 || { echo "FAILED: $*" >&2; return 1; }; t1=$(now)
    b=$(perl -e "printf '%.4f', ($t1 - $t0) < $b ? ($t1 - $t0) : $b")
    i=$((i + 1))
  done
  echo "$b"
}
rel() { printf '%s' "$1" | sed 's|^/||'; }
srcs=""; for f in src/*.clvr; do srcs="$srcs $(rel "$here/$f")"; done
lines=$(cat src/*.clvr | wc -l | tr -d ' ')
cfront() { (cd / && "$CORE" c $srcs -o "$(rel "$B/self.c")"); }
csplit() { (cd / && "$CORE" split $srcs -o "$(rel "$B/split")/"); }
mkdir -p "$B/split"
lfront() { "$CLEVER" c src/main.clvr -o "$B/lean.c"; }
lexe() { "$CLEVER" c src/main.clvr --exe -o "$B/lean-exe"; }
ledit() { t=$(now); perl -pi -e "s/unterminated block comment[^\"]*\"/unterminated block comment $t\"/" src/lex.clvr; lexe; }
cbuild() { CLEVERC_CORE=$CORE "$here/bin/cleverc" build src/*.clvr -o "$B/cleverc-exe"; }
cbuild_cold() { rm -rf "$B/cache"; CLEVERC_CACHE=$B/cache cbuild; }
cbuild_warm() { CLEVERC_CACHE=$B/cache cbuild; }
echo "load average at start: $(sysctl -n vm.loadavg)"
echo "machine: $(sysctl -n machdep.cpu.brand_string), $(sysctl -n hw.ncpu) cores; cleverc source: $lines lines in $(ls src/*.clvr | wc -l | tr -d ' ') files"
echo
echo "## 1. cleverc compiling itself"
a=$(best cfront); b=$(best lfront)
echo "  .clvr -> C (one unit)        cleverc ${a}s   Lean clever ${b}s   speedup $(perl -e "printf '%.0f', $b / $a")x"
a=$(best csplit)
echo "  .clvr -> C (split units)     cleverc ${a}s"
a=$(best cbuild_cold); b=$(best lexe)
echo "  native exe, cold             cleverc ${a}s   Lean clever ${b}s   speedup $(perl -e "printf '%.1f', $b / $a")x"
cbuild_warm >/dev/null 2>&1
a=$(best cbuild_warm)
echo "  native exe, no-op rebuild    cleverc ${a}s   (every unit's .o from the content cache)"
# a one-line code edit in one file (an error message of the lexer): its unit recompiles
cp src/lex.clvr "$B/lex.bak"
edit() { t=$(now); perl -pi -e "s/unterminated block comment[^\"]*\"/unterminated block comment $t\"/" src/lex.clvr; cbuild_warm; }
a=$(best edit)
b=$(best ledit)
cp "$B/lex.bak" src/lex.clvr
echo "  native exe, 1-line edit      cleverc ${a}s   Lean clever ${b}s   speedup $(perl -e "printf '%.1f', $b / $a")x"
echo
echo "## 2. the differential test programs that pass (out/cases/results.txt)"
cases=/Users/betterclever/projects/cleverlang/tests/cases
list=$(grep '^PASS' out/cases/results.txt | awk '{print $2}')
n=$(echo "$list" | wc -w | tr -d ' ')
cfiles=""; for t in $list; do cfiles="$cfiles $t"; done
call_c() { for t in $cfiles; do (cd / && "$CORE" harness "$(rel "$cases/$t.clvr")" -o "$(rel "$B/t.c")") || return 1; done; }
call_l() { for t in $cfiles; do "$CLEVER" c "$cases/$t.clvr" -o "$B/t.c" || return 1; done; }
a=$(best call_c); b=$(best call_l)
echo "  $n programs .clvr -> C       cleverc ${a}s   Lean clever ${b}s   speedup $(perl -e "printf '%.0f', $b / $a")x"
