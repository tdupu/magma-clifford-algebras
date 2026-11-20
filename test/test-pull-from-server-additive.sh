#!/usr/bin/env bash
# Static guard for pull-from-server.sh's default merge semantics.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/magma/scripts/pull-from-server.sh"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

bash -n "$SCRIPT"

grep -q 'REPLACE_CANONICAL=false' "$SCRIPT" \
    || fail "default pull mode must be additive"

grep -q -- '--replace' "$SCRIPT" \
    || fail "exact mirror mode must be explicit"

grep -q 'hecke_gamma0_abelianization' "$SCRIPT" \
    || fail "Hecke abelianization packet DATA dir must be pulled"

grep -q 'rsync_args=(-a)' "$SCRIPT" \
    || fail "canonical sync must start without --delete"

grep -Fq 'rsync_args+=(--delete)' "$SCRIPT" \
    || fail "--delete must be gated behind replace mode"

if grep -Fq 'rsync -a --delete "$LATEST/$dir/"' "$SCRIPT"; then
    fail "canonical sync must not hard-code --delete"
fi

echo "test-pull-from-server-additive.sh: OK"
