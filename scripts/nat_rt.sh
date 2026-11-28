#!/bin/sh
# The runtime source of `cleverc --backend=nat`: clever-nat's rt/natrt.clvr (its working tree,
# or NAT_REV) followed by the bridge's system header and runtime: out/nat-rt.clvr (arm64 macOS)
# and out/nat-rt-x64.clvr (x86-64 Linux). bin/cleverc passes it to clever-nat as NAT_RT.
set -e
here=$(cd "$(dirname "$0")/.." && pwd -P)
NAT=${CLEVER_NAT:-/Users/betterclever/projects/clever-nat}
mkdir -p "$here/out"
if [ -n "$NAT_REV" ]; then git -C "$NAT" show "$NAT_REV:rt/natrt.clvr" > "$here/out/natrt.cur.clvr"
else cp "$NAT/rt/natrt.clvr" "$here/out/natrt.cur.clvr"; fi
cat "$here/out/natrt.cur.clvr" "$here/rt/cbnat_sys_a64.clvr" "$here/rt/cbnat_rt.clvr" > "$here/out/nat-rt.clvr"
cat "$here/out/natrt.cur.clvr" "$here/rt/cbnat_sys_x64.clvr" "$here/rt/cbnat_rt.clvr" > "$here/out/nat-rt-x64.clvr"
echo "wrote out/nat-rt.clvr, out/nat-rt-x64.clvr (clever-nat $(git -C "$NAT" rev-parse --short HEAD) natrt + bridge runtime)"
