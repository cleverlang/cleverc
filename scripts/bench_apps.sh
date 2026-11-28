#!/usr/bin/env bash
# Build times of clever-redis and clever-sqlite: cleverc vs the Lean `clever`, wall clock, best
# of N. Each app is copied (with the std its clever.toml reaches) under /tmp/cleverc-apps/bench.
#   .clvr -> C:          cleverc `c` (one unit)       vs  `clever c src/main.clvr -o F.c`
#   cold native build:   `cleverc build` (empty cache) vs `clever c --exe --release` (empty cache)
#   1-line edit rebuild: a string literal of src/main.clvr changed, then the same builds with
#                        their caches warm from the previous build
# The Lean build caches live in CLEVER_BUILD_CACHE (its default is ~/.clever/build), set per
# measurement here; cleverc's in CLEVERC_CACHE.
#   scripts/bench_apps.sh redis|sqlite [N]
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
app=$1
N=${2:-3}
export CLEVERC_CORE=${CLEVERC_CORE:-$here/out/dev/cleverc-core}
export PATH="$PATH:$HOME/.elan/toolchains/leanprover--lean4---v4.34.0/bin"
B=/tmp/cleverc-apps/bench
case $app in
  redis)
    SRC=/Users/betterclever/projects/clever-redis
    LEAN=/Users/betterclever/projects/cleverlang-buildsys-v2/.lake/build/bin/clever
    STDFROM=/Users/betterclever/projects/cleverlang-buildsys-v2/lib/std; STDTO=$B/cleverlang-buildsys-v2/lib
    EDIT='s/clever-redis: Ready to accept connections[^"]*"/clever-redis: Ready to accept connections TAG tcp on port "/' ;;
  sqlite)
    SRC=/Users/betterclever/projects/clever-sqlite
    LEAN=/Users/betterclever/projects/cleverlang/.lake/build/bin/clever
    STDFROM=/Users/betterclever/projects/cleverlang/lib/std; STDTO=$B/cleverlang/lib
    EDIT='s/m.append\(b"Error: [^"]*"\)/m.append(b"Error: TAG")/' ;;
  *) echo "usage: scripts/bench_apps.sh redis|sqlite [N]"; exit 2 ;;
esac
mkdir -p "$STDTO"
[ -d "$STDTO/std" ] || cp -R "$STDFROM" "$STDTO/"
A=$B/$(basename "$SRC")
rm -rf "$A"; rsync -a --exclude out "$SRC" "$B/"
mkdir -p "$A/out"
cd "$A"
now() { perl -MTime::HiRes=time -e 'printf "%.4f\n", time'; }
best() { # best wall time of N runs of "$@"
  local b=999999 i=0 t0 t1
  while [ $i -lt $N ]; do
    t0=$(now); "$@" > /dev/null 2>&1 || { echo "FAILED: $*" >&2; return 1; }; t1=$(now)
    b=$(perl -e "printf '%.3f', ($t1 - $t0) < $b ? ($t1 - $t0) : $b")
    i=$((i + 1))
  done
  echo "$b"
}
lines=$(cat $(find src -name '*.clvr') | wc -l | tr -d ' ')
c_front() { "$here/bin/cleverc" c src/main.clvr -o out/cc.c; }
l_front() { rm -rf "$B/lcache"; CLEVER_BUILD_CACHE=$B/lcache "$LEAN" c src/main.clvr -o out/lean.c; }
c_cold() { rm -rf "$B/ccache"; CLEVERC_CACHE=$B/ccache "$here/bin/cleverc" build src/main.clvr -o out/cc-exe; }
l_cold() { rm -rf "$B/lcache"; CLEVER_BUILD_CACHE=$B/lcache "$LEAN" c src/main.clvr --exe --release -o out/lean-exe; }
edit() { perl -pi -e "\$t = '$(now)'; $(printf '%s' "$EDIT" | sed 's/TAG/$t/')" src/main.clvr; }
c_edit() { edit; CLEVERC_CACHE=$B/ccache "$here/bin/cleverc" build src/main.clvr -o out/cc-exe; }
l_edit() { edit; CLEVER_BUILD_CACHE=$B/lcache "$LEAN" c src/main.clvr --exe --release -o out/lean-exe; }
echo "clever-$app: $lines lines of .clvr ($(find src -name '*.clvr' | wc -l | tr -d ' ') files, packages $(sed -n 's/^name = "\(.*\)"/\1/p' src/clever.toml) + deps); best of $N, wall clock"
echo "machine: $(sysctl -n machdep.cpu.brand_string), $(sysctl -n hw.ncpu) cores; load average at start: $(sysctl -n vm.loadavg)"
a=$(best c_front); b=$(best l_front)
echo "  .clvr -> C             cleverc ${a}s   Lean clever ${b}s   speedup $(perl -e "printf '%.1f', $b / $a")x"
a=$(best c_cold); b=$(best l_cold)
echo "  native exe, cold       cleverc ${a}s   Lean clever ${b}s   speedup $(perl -e "printf '%.1f', $b / $a")x"
c_cold > /dev/null 2>&1; l_cold > /dev/null 2>&1
a=$(best c_edit); b=$(best l_edit)
grep -q 'TAG\|[0-9]\{10\}\.[0-9]' src/main.clvr || { echo "the edit did not apply"; exit 1; }
echo "  native exe, 1-line edit cleverc ${a}s   Lean clever ${b}s   speedup $(perl -e "printf '%.1f', $b / $a")x"
echo "  (Lean: \`$LEAN c src/main.clvr --exe --release\`, its build cache emptied for the cold build, warm for the edit;"
echo "   cleverc: \`bin/cleverc build src/main.clvr\` (split units, clang -O2 in parallel, .o cache by content))"
