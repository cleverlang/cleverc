#!/bin/sh
# Stage 0: the Lean reference compiler builds cleverc (src/*.clvr) into out/stage1/cleverc-core.
set -e
cd "$(dirname "$0")"
CLEVER=${CLEVER:-/Users/betterclever/projects/cleverlang/.lake/build/bin/clever}
export PATH="$PATH:$HOME/.elan/toolchains/leanprover--lean4---v4.34.0/bin"
mkdir -p out/stage1
"$CLEVER" c src/main.clvr --exe -o out/stage1/cleverc-core "$@"
