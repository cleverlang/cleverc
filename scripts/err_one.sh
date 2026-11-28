#!/bin/sh
# one negative case: REJECT (with the first message) or ACCEPT
here=$(cd "$(dirname "$0")/.." && pwd)
f=$1; n=$(basename "$f" .clvr)
if msg=$("$here/bin/cleverc" check "$f" 2>&1 >/dev/null); then echo "ACCEPT $n"
else echo "REJECT $n: $(printf '%s' "$msg" | grep -v '^$' | head -1 | sed 's|.*/tests/cases/||' | cut -c1-160)"; fi
