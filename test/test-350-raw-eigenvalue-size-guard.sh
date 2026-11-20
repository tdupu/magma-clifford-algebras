#!/usr/bin/env bash
# test-350-raw-eigenvalue-size-guard.sh
#
# Regression test for the #350 eigenvalue-serialization size guard in
# magma/package-LMFDB.mag :: gamma0_hecke_packet_json_rational.
#
# SCOPE / HONESTY NOTE
# --------------------
# Magma is NOT assumed to be available, and the guarded function is a
# file-local `function` (not an `intrinsic`), so it cannot be called from a
# Magma test script either. This test therefore checks STRUCTURE and
# CONSTANTS, not Magma runtime behavior:
#
#   A. The guard exists and is ordered correctly: the length check sits
#      between the rational fast-path and the `[* "raw", s *]` return, so
#      rational eigenvalues (every currently-stored packet) are untouched.
#   B. The default threshold, read out of the source, lies strictly between
#      a legitimate per-orbit eigenvalue string ("-r.1 + 13", 9 chars) and
#      the pathological degree-576 compositum string measured in #350
#      (~10.3 MB). A threshold outside that band fails.
#   C. The documented env override HECKE_MAX_RAW_EIG_CHARS is honored and
#      0 disables the guard.
#   D. MUTATION CONTROL: with the guard deleted from a scratch copy of the
#      source, check A must FAIL. This is what makes A a real check
#      rather than a check that cannot fail (policy P6.2).
#   E. The guard emits the named "DISPATCH: ERROR reason=<tag> item=<label>"
#      sentinel BEFORE it raises, in the same form as the eight other loud
#      -error sites in package-LMFDB.mag (#274). Without it the guard's exit
#      is anonymous in the worker log -- dispatch-hecke-gamma0-ab.mag:90 has
#      no try/catch, so it is indistinguishable from an OOM kill.
#   E2. MUTATION CONTROL for E, same scratch copy: check E must FAIL there.
#
# What is NOT covered: that Magma's `error` actually fires at runtime, that
# Substring/StringToInteger behave as expected, or that the packet writer
# aborts cleanly. Those need a Magma run.
#
# Run from magma/test/:  bash test-350-raw-eigenvalue-size-guard.sh

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PKG="$REPO_ROOT/magma/package-LMFDB.mag"
TMP=$(mktemp -d -t raw-eig-guard-XXXXXX)
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0

ok()   { echo "$1 ✓"; pass=$((pass+1)); }
bad()  { echo "$1 FAIL — $2"; fail=$((fail+1)); }

# Extract the body of gamma0_hecke_packet_json_rational from a given file.
extract_fn() {
    awk '/^function gamma0_hecke_packet_json_rational\(/,/^end function;$/' "$1"
}

# ─────────────────────────────────────────────────────────────────────────────
# (A) Guard present and correctly ordered
# ─────────────────────────────────────────────────────────────────────────────
check_A() {
    local src="$1" body
    body="$(extract_fn "$src")"
    [[ -n "$body" ]] || return 1

    # Line numbers within the function body.
    local l_rational l_check l_raw
    l_rational=$(echo "$body" | grep -n 'Numerator(q)'                  | head -1 | cut -d: -f1)
    l_check=$(echo    "$body" | grep -n 'gamma0_hecke_packet_raw_eig_char_limit(' | head -1 | cut -d: -f1)
    l_raw=$(echo      "$body" | grep -n '\[\* "raw", s \*\]'            | head -1 | cut -d: -f1)

    [[ -n "$l_rational" && -n "$l_check" && -n "$l_raw" ]] || return 1
    # rational fast-path first, then the size check, then the raw return
    (( l_rational < l_check && l_check < l_raw )) || return 1
    # an `error` must actually be raised in between
    echo "$body" | sed -n "${l_check},${l_raw}p" | grep -q 'error ' || return 1
    return 0
}

if check_A "$PKG"; then
    ok "A. size guard sits between the rational fast-path and the raw return, and raises"
else
    bad "A." "guard missing, out of order, or does not raise in gamma0_hecke_packet_json_rational"
fi

# ─────────────────────────────────────────────────────────────────────────────
# (B) Default threshold is in the band [good eigenvalue, pathological eigenvalue]
# ─────────────────────────────────────────────────────────────────────────────
# Reference sizes, both from issue #350:
#   GOOD: the sibling packet …11.1 prints per-orbit values like "-r.1 + 13".
#   BAD:  the …11.2 packet printed ~10.3 MB per eigenvalue (8 systems x 4 ops
#         ~= 305 MB), via a degree-576 compositum.
GOOD_CHARS=9
BAD_CHARS=10300000

LIMIT=$(awk '/^function gamma0_hecke_packet_raw_eig_char_limit\(/,/^end function;$/' "$PKG" \
        | grep -Eo 'return [0-9]+;' | head -1 | grep -Eo '[0-9]+')

if [[ -z "$LIMIT" ]]; then
    bad "B." "could not read a default threshold out of gamma0_hecke_packet_raw_eig_char_limit"
elif (( LIMIT > GOOD_CHARS && LIMIT < BAD_CHARS )); then
    ok "B. default threshold ${LIMIT} passes a legitimate ${GOOD_CHARS}-char eigenvalue and trips the ${BAD_CHARS}-char #350 eigenvalue"
else
    bad "B." "threshold ${LIMIT} is outside the band (${GOOD_CHARS}, ${BAD_CHARS}) — it would either reject valid eigenvalues or fail to catch #350"
fi

# Sanity on the margin: the threshold should be comfortably above anything a
# per-orbit quartic Hecke field can print. 1 KB is already generous.
if [[ -n "$LIMIT" ]] && (( LIMIT >= 1024 )); then
    ok "B2. threshold leaves >= 1 KB of headroom for legitimate number-field eigenvalues"
else
    bad "B2." "threshold ${LIMIT:-<none>} is under 1 KB — too tight for legitimate number-field eigenvalues"
fi

# ─────────────────────────────────────────────────────────────────────────────
# (C) Documented env override exists, and 0 disables
# ─────────────────────────────────────────────────────────────────────────────
if grep -q 'GetEnv("HECKE_MAX_RAW_EIG_CHARS")' "$PKG" \
   && extract_fn "$PKG" | grep -q 'limit gt 0'; then
    ok "C. HECKE_MAX_RAW_EIG_CHARS override is wired up and 0 disables the guard"
else
    bad "C." "missing HECKE_MAX_RAW_EIG_CHARS override or the 'limit gt 0' disable path"
fi

# ─────────────────────────────────────────────────────────────────────────────
# (D) Mutation control — with the guard removed, (A) must fail
# ─────────────────────────────────────────────────────────────────────────────
MUT="$TMP/package-LMFDB.mutated.mag"
# Restore the pre-#350 body: rational fast-path, then an unguarded raw return.
python3 - "$PKG" "$MUT" <<'PY'
import re, sys
src, dst = sys.argv[1], sys.argv[2]
s = open(src).read()
m = re.search(r'^function gamma0_hecke_packet_json_rational\(.*?^end function;$',
              s, re.M | re.S)
assert m, "could not locate gamma0_hecke_packet_json_rational to mutate"
# Keep the signature; remove ONLY the guard, so the mutation isolates it.
pre350 = ('function gamma0_hecke_packet_json_rational(x : item := "")\n'
          '    ok, q := IsCoercible(Rationals(), x);\n'
          '    if ok then\n'
          '        return [* Integers() ! Numerator(q), Integers() ! Denominator(q) *];\n'
          '    end if;\n'
          '    return [* "raw", Sprintf("%o", x) *];\n'
          'end function;')
open(dst, 'w').write(s[:m.start()] + pre350 + s[m.end():])
PY

if [[ -s "$MUT" ]]; then
    if check_A "$MUT"; then
        bad "D." "mutation control: check (A) still passed with the guard removed — (A) cannot fail and is worthless"
    else
        ok "D. mutation control: removing the guard makes check (A) fail, as it must"
    fi
else
    bad "D." "could not build the mutated source"
fi

# ─────────────────────────────────────────────────────────────────────────────
# (E) The guard emits the named DISPATCH sentinel before it raises
# ─────────────────────────────────────────────────────────────────────────────
# dispatch-hecke-gamma0-ab.mag:90 calls create_lmfdb_gamma0_hecke_packet with no
# try/catch, so a bare `error` exits the worker with no reason= fingerprint --
# indistinguishable in history.log from an OOM kill, after ~4h of recompute.
# The eight other loud-error sites in package-LMFDB.mag (#274) all print
#     DISPATCH: ERROR reason=<tag> item=<label>
# immediately before their `error`. This one must too.
check_E() {
    local src="$1" body l_limit l_sentinel l_error
    body="$(extract_fn "$src")"
    [[ -n "$body" ]] || return 1

    l_limit=$(echo    "$body" | grep -n 'gamma0_hecke_packet_raw_eig_char_limit(' | head -1 | cut -d: -f1)
    l_sentinel=$(echo "$body" | grep -n 'DISPATCH: ERROR reason=raw_eigenvalue_too_large item=%o' | head -1 | cut -d: -f1)
    l_error=$(echo    "$body" | grep -n 'error Sprintf('                          | head -1 | cut -d: -f1)

    [[ -n "$l_limit" && -n "$l_sentinel" && -n "$l_error" ]] || return 1
    # the sentinel must sit inside the guard and strictly before the raise
    (( l_limit < l_sentinel && l_sentinel < l_error )) || return 1
    return 0
}

if check_E "$PKG"; then
    ok "E. guard prints DISPATCH: ERROR reason=raw_eigenvalue_too_large item=<label> before raising"
else
    bad "E." "guard raises with no named DISPATCH sentinel, or the sentinel is not ordered before the raise"
fi

if [[ -s "$MUT" ]]; then
    if check_E "$MUT"; then
        bad "E2." "mutation control: check (E) still passed with the guard removed — (E) cannot fail"
    else
        ok "E2. mutation control: removing the guard makes check (E) fail, as it must"
    fi
else
    bad "E2." "could not build the mutated source"
fi

echo
echo "passed: $pass   failed: $fail"
[[ $fail -eq 0 ]]
