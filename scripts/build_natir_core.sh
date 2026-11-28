#!/bin/sh
# Build out/natir-core: clever-nat's optimizer and backends (read-only sources of
# /Users/betterclever/projects/clever-nat at a pinned commit, or its working tree with
# NAT_REV=worktree) with the bridge's NatIR text front end (natbridge/*.clvr), compiled by the
# Lean reference compiler as clever-nat's own scripts/build.sh does. Also writes
# out/nat-rt.clvr: clever-nat's rt/natrt.clvr followed by rt/cbnat_rt.clvr.
#   scripts/build_natir_core.sh
set -e
here=$(cd "$(dirname "$0")/.." && pwd -P)
NAT=${CLEVER_NAT:-/Users/betterclever/projects/clever-nat}
REV=${NAT_REV:-32a436f}
CLEVER=${CLEVER:-/Users/betterclever/projects/cleverlang/.lake/build/bin/clever}
export PATH="$PATH:$HOME/.elan/toolchains/leanprover--lean4---v4.34.0/bin"
src=$here/out/natir-src
mkdir -p "$src"
find "$src" -name '*.clvr' -type f -exec rm -f {} +
if [ "$REV" = worktree ]; then
  cp -R "$NAT/src/." "$src/"
  cp "$NAT/rt/natrt.clvr" "$here/out/natrt.base.clvr"
else
  git -C "$NAT" archive "$REV" src | tar -x -C "$src" --strip-components=1
  git -C "$NAT" show "$REV:rt/natrt.clvr" > "$here/out/natrt.base.clvr"
fi
rm -f "$src/main.clvr" "$src/vectest.clvr" "$src/x64_selftest.clvr"
cp "$here"/natbridge/*.clvr "$src/"
# the stop-gap loader's runtime (the pinned natrt); the default runtime of `--backend=nat`
# (clever-nat's own compile-ir) is written by scripts/nat_rt.sh
cat "$here/out/natrt.base.clvr" "$here/rt/cbnat_sys_a64.clvr" "$here/rt/cbnat_rt.clvr" > "$here/out/natir-core-rt.clvr"
cd "$src" && "$CLEVER" c main.clvr --exe -o "$here/out/natir-core" </dev/null
echo "built out/natir-core (clever-nat $REV + natbridge)"
