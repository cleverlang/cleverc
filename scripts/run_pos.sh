#!/bin/sh
# False-positive guard: `cleverc check` over every program that must be accepted: the
# non-err tests/cases, lib/std and lib/crypto files, clever-sat, clever-json, and cleverc's
# own src/. Writes "OK name" / "REJ name: msg" lines to OUT (default out/pos.txt).
#   scripts/run_pos.sh [OUT]
here=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-$here/out/pos.txt}
CL=/Users/betterclever/projects/cleverlang
one() {
  if msg=$("$here/bin/cleverc" check "$@" 2>&1 >/dev/null); then echo "OK $1"
  else echo "REJ $1: $(printf '%s' "$msg" | grep -v '^$' | head -1 | cut -c1-160)"; fi
}
export -f one 2>/dev/null
{
  ls "$CL"/tests/cases/*.clvr | grep -v '/err_' | xargs -n1 -P "$(sysctl -n hw.ncpu)" sh -c 'f=$1; if msg=$("'"$here"'/bin/cleverc" check "$f" 2>&1 >/dev/null); then echo "OK $f"; else echo "REJ $f: $(printf "%s" "$msg" | grep -v "^$" | head -1 | cut -c1-160)"; fi' _
  for f in "$CL"/lib/std/*.clvr "$CL"/lib/crypto/*.clvr; do one "$f"; done
  one /Users/betterclever/projects/clever-sat/sat/main.clvr
  one /Users/betterclever/projects/clever-json/src/json.clvr
  one "$here"/src/main.clvr
} | sed "s|$CL/||; s|/Users/betterclever/projects/||" | sort > "$out"
echo "OK: $(grep -c '^OK' "$out")  REJ: $(grep -c '^REJ' "$out")"
