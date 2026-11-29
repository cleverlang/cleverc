#!/bin/sh
# Lower every tests/cases/*.clvr with the direct native emitter (no native compile) and list what
# it does not lower yet: out/nat_unsup/by_case.txt (case: constructs) and counts.txt (construct:
# how many cases it blocks, and how many it blocks alone).
here=$(cd "$(dirname "$0")/.." && pwd -P)
cases=${1:-/Users/betterclever/projects/cleverlang/tests/cases}
O=$here/out/nat_unsup; rm -rf "$O"; mkdir -p "$O/w"
core=$here/out/dev/cleverc-core
# the std and prelude bin/cleverc passes
RT=${CLEVER_RUNTIME:-/Users/betterclever/projects/cleverlang/runtime}
std=$(cd "$(dirname "$RT")/lib/std" 2>/dev/null && pwd -P | sed 's|^/||')
pre=$(cd "$(dirname "$RT")/Clever/Prelude" 2>/dev/null && pwd -P | sed 's|^/||')
opt=""; [ -n "$std" ] && opt="--std $std"; [ -n "$pre" ] && opt="$opt --prelude $pre"
for f in "$cases"/*.clvr; do
  [ -f "${f%.clvr}.expect" ] || continue
  n=$(basename "$f" .clvr)
  (cd / && "$core" nat-harness $opt "${f#/}" -o "${O#/}/w/$n.natir" >/dev/null 2>&1)
  if [ -f "$O/w/$n.natir.unsup" ]; then
    k=$(sed 's/ (kind [0-9]*\(.*\))$/\1/; s/^this method /m:/; s/^a call whose instance was not found /inst:/; s/^this call  *[0-9]* /call:/' "$O/w/$n.natir.unsup" | sed 's/^ //' | sort -u | tr '\n' ';')
    echo "$n: $k"
  elif [ ! -f "$O/w/$n.natir" ]; then echo "$n: !lowering failed"
  fi
done > "$O/by_case.txt"
tr ';' '\n' < "$O/by_case.txt" | sed 's/^[^:]*: //' | grep -v '^$' | sort | uniq -c | sort -rn > "$O/counts.txt"
awk -F': ' '{ n = split($2, a, ";"); if (n == 2) print a[1] }' "$O/by_case.txt" | sort | uniq -c | sort -rn > "$O/alone.txt"
echo "blocked cases: $(wc -l < "$O/by_case.txt")"
