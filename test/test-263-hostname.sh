#!/usr/bin/env bash
#
# test-263-hostname.sh — regression test for issue #263.
#
# Issue: magma/scripts/dispatch.sh called the external `hostname` command at
# lines 278 and 282, producing `hostname: command not found` on aia-s27 where
# the binary isn't on PATH for the daemon's shell context. The fix was to
# replace `$(hostname)` with `${HOSTNAME}` (a bash built-in) at both sites.
#
# This test:
#   1. Verifies the dispatch.sh script parses (bash -n).
#   2. Verifies the email-transport block of dispatch.sh no longer contains
#      $(hostname) at the patched sites (uses ${HOSTNAME} instead).
#   3. Sources a tiny shim that mimics the patched call sites and verifies:
#        - ${HOSTNAME} is non-empty when invoked
#        - no `hostname: command not found` appears on stderr, even when
#          /usr/bin/hostname is masked out of PATH.

set -u

THIS_DIR="$(cd "$(dirname "$0")" && pwd)"
DISPATCH="$THIS_DIR/../scripts/dispatch.sh"

fail=0

# ---- 1. Syntax check ----------------------------------------------------
if bash -n "$DISPATCH" 2>/tmp/test-263-syntax.err; then
    echo "PASS: bash -n dispatch.sh"
else
    echo "FAIL: bash -n dispatch.sh"
    cat /tmp/test-263-syntax.err
    fail=1
fi

# ---- 2. No $(hostname) appears anywhere in dispatch.sh ------------------
# The original issue named lines 278 + 282 (send_crash_alert), but the same
# bug pattern existed at lines 231 (test_email_transport), 273 (send_digest),
# and 317 (send_discovery_email). All five sites should use ${HOSTNAME}.
if grep -qE '\$\(hostname\)|`hostname`' "$DISPATCH"; then
    echo "FAIL: dispatch.sh still contains \$(hostname) or backtick-hostname"
    grep -nE '\$\(hostname\)|`hostname`' "$DISPATCH"
    fail=1
else
    echo "PASS: no \$(hostname) anywhere in dispatch.sh"
fi

# Per-site spot-check for traceability against the issue body.
for fn in test_email_transport send_digest send_crash_alert send_discovery_email; do
    block="$(sed -n "/^${fn}()/,/^}/p" "$DISPATCH")"
    if grep -q '\${HOSTNAME}' <<<"$block"; then
        echo "PASS: ${fn} uses \${HOSTNAME}"
    else
        echo "FAIL: ${fn} does not reference \${HOSTNAME}"
        fail=1
    fi
done

# ---- 3. ${HOSTNAME} is non-empty and PATH-independent --------------------
# The patched expressions must expand to a non-empty string using only bash
# built-ins (no external `hostname` binary). We point at /bin/bash by absolute
# path and clear PATH so external `hostname` cannot be found; `echo` is a
# bash built-in, so it survives an empty PATH. If the fix had not landed,
# dispatch.sh's `$(hostname)` would print `hostname: command not found` on
# stderr; with `${HOSTNAME}` it must not.
shim_out="$(PATH='' /bin/bash -c 'echo "subject1=[dispatch] 6h digest — ${HOSTNAME}"; echo "subject2=[dispatch] CRASH — all workers dead on ${HOSTNAME}"; echo "body=dispatch.sh on ${HOSTNAME}: all workers died"' 2>/tmp/test-263-shim.err)"
shim_rc=$?

if [[ $shim_rc -ne 0 ]]; then
    echo "FAIL: shim exited non-Zero ($shim_rc)"
    cat /tmp/test-263-shim.err
    fail=1
else
    echo "PASS: shim exited 0 under empty PATH"
fi

if grep -q 'hostname: command not found' /tmp/test-263-shim.err; then
    echo "FAIL: 'hostname: command not found' appeared on stderr"
    cat /tmp/test-263-shim.err
    fail=1
else
    echo "PASS: no 'hostname: command not found' on stderr"
fi

# Each subject/body line must contain a non-empty hostname after the marker.
check_nonempty() {
    local label="$1" line="$2" marker="$3"
    local value="${line#*$marker}"
    if [[ -n "${value// /}" ]]; then
        echo "PASS: $label has non-empty \${HOSTNAME} (value: '$value')"
    else
        echo "FAIL: $label has empty \${HOSTNAME}"
        fail=1
    fi
}

while IFS= read -r line; do
    case "$line" in
        subject1=*) check_nonempty "subject1" "$line" "digest — " ;;
        subject2=*) check_nonempty "subject2" "$line" "dead on " ;;
        body=*)     check_nonempty "body"     "$line" "dispatch.sh on " ;;
    esac
done <<<"$shim_out"

# ---- summary ------------------------------------------------------------
if [[ $fail -eq 0 ]]; then
    echo "ALL CHECKS PASSED (test-263-hostname.sh)"
    exit 0
else
    echo "FAILURES DETECTED (test-263-hostname.sh)"
    exit 1
fi
