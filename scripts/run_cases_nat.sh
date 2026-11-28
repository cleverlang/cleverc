#!/bin/sh
# Differential test sweep over cleverlang tests/cases/*.clvr that have a .expect file.
#   scripts/run_cases.sh [CASES_DIR] [OUTDIR]     results in OUTDIR/results.txt
here=$(cd "$(dirname "$0")/.." && pwd)
cases=${1:-/Users/betterclever/projects/cleverlang/tests/cases}
out=${2:-$here/out/cases_nat}
rm -rf "$out"; mkdir -p "$out"
ls "$cases"/*.expect | grep -v '\.native\.expect$' | sed 's/\.expect$/.clvr/' |
  xargs -P "$(sysctl -n hw.ncpu)" -n1 -I{} "$here/scripts/case_nat.sh" {} "$out" | sort > "$out/results.txt"
echo "PASS:  $(grep -c '^PASS' "$out/results.txt")"
echo "FAIL:  $(grep -c '^FAIL' "$out/results.txt")"
echo "CFAIL: $(grep -c '^CFAIL' "$out/results.txt")"
