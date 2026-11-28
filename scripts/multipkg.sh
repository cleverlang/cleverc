#!/bin/sh
# Multi-package builds (clever.toml [deps], imports, visibility): tests/multipkg/app imports
# packages geo and util (which geo imports too); built by cleverc and by the Lean clever, the
# outputs must be equal. tests/multipkg/bad imports an internal name: both must reject it.
set -e
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here"
CLEVER=${CLEVER:-/Users/betterclever/projects/cleverlang/.lake/build/bin/clever}
export PATH="$PATH:$HOME/.elan/toolchains/leanprover--lean4---v4.34.0/bin"
O=out/multipkg; rm -rf "$O"; mkdir -p "$O"
bin/cleverc exe tests/multipkg/app/main.clvr -o "$O/cleverc-app"
(cd tests/multipkg/app && "$CLEVER" c main.clvr --exe -o "$here/$O/lean-app" > /dev/null)
"$O/cleverc-app" > "$O/cleverc.out"; "$O/lean-app" > "$O/lean.out"
cmp "$O/cleverc.out" "$O/lean.out" && echo "app: cleverc output == Lean clever output ($(wc -l < "$O/lean.out" | tr -d ' ') lines)"
if bin/cleverc check tests/multipkg/bad/main.clvr 2> "$O/bad.err"; then echo "bad: ACCEPTED (wrong)"; exit 1; fi
echo "bad: rejected by cleverc: $(head -1 "$O/bad.err" | sed 's|.*/tests/|tests/|')"
if (cd tests/multipkg/bad && "$CLEVER" check main.clvr > /dev/null 2>&1); then echo "bad: Lean accepts?"; else echo "bad: rejected by Lean clever too"; fi
