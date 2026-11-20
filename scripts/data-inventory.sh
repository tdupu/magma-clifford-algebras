#!/usr/bin/env bash
# data-inventory.sh — per-algebra inventory of local DATA/ coverage.
#
# Walks magma/DATA/ and reports, for the Clifford-Bianchi pipeline:
#   1. An Orders / SL2 summary line (how many orders have SL2 computed).
#   2. A per-algebra Subgroups table (count, rank coverage, hr>0, max
#      index, cbmf eigenform coverage).
#   3. A per-algebra Gamma0 table (count, rank coverage, hr>0, max
#      level_norm/pdet, max index, cbmf eigenform coverage).
#
# Designed to be invoked from the status-report skill (Step 2b) so the
# decision-maker sees not only "which pipeline jobs are running" but
# also "how much of each tier's output has actually landed and where
# the gaps are."
#
# DATA file pipe-separated field positions (alphabetical schemas in
# magma/package-LMFDB.mag):
#   Subgroups (LMFDBPSL2GrpCliffSub_ATTRS, 24 fields):
#     field 6 = homological_rank,  field 7 = index
#   Gamma0    (LMFDBGrpSL2CliffGamma0_ATTRS, 17 fields):
#     field 6 = homological_rank,  field 7 = index,  field 9 = level_norm
# A value of "\N" or empty means "not yet computed".
#
# Compatible with bash 3.2 (macOS system bash) and later — uses no
# associative arrays.
#
# Usage:
#   bash data-inventory.sh                # plain text tables to stdout
#   bash data-inventory.sh --json         # JSON object to stdout
#   DATA_DIR=/path/to/DATA bash data-inventory.sh
#   bash data-inventory.sh --data-dir /path/to/DATA
#
# Exit codes:
#   0 — inventory ran (even if DATA is missing or empty; absence is data)
#   2 — bad CLI usage

set -uo pipefail

# ---------------------------------------------------------------- CLI ---

emit_json=0
data_dir_override=""

while [ $# -gt 0 ]; do
    case "$1" in
        --json)     emit_json=1; shift ;;
        --data-dir) data_dir_override="${2:-}"; shift 2 ;;
        -h|--help)
            sed -n '2,36p' "$0"
            exit 0
            ;;
        *)
            echo "data-inventory.sh: unknown argument: $1" >&2
            echo "Try --help." >&2
            exit 2
            ;;
    esac
done

# ----------------------------------------------------------- locate DATA ---

if [ -n "$data_dir_override" ]; then
    DATA="$data_dir_override"
elif [ -n "${DATA_DIR:-}" ]; then
    DATA="$DATA_DIR"
else
    repo_root="$(git rev-parse --show-toplevel 2>/dev/null || true)"
    if [ -n "$repo_root" ]; then
        DATA="$repo_root/magma/DATA"
    else
        DATA="$(cd "$(dirname "$0")/../DATA" 2>/dev/null && pwd || true)"
    fi
fi

# ---------------------------------------------------------- helpers ---

count_entries() {
    local d="$1"
    [ -d "$d" ] || { echo 0; return; }
    find "$d" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l | tr -d ' '
}

# pct A B  → integer percentage A/B, or "-" when B == 0
pct() {
    local num="$1" den="$2"
    if [ "${den:-0}" -le 0 ] 2>/dev/null; then echo "-"; return; fi
    awk -v n="$num" -v d="$den" 'BEGIN { printf "%d", (n*100)/d }'
}

# Strip an order label down to its algebra prefix.
#   2.1.1    -> 2.1     3.1_1.4  -> 3.1_1     3.2_3.x  -> 3.2_3
algebra_of() {
    printf '%s' "$1" | sed -E 's/^([0-9]+\.[0-9A-Za-z_]+).*/\1/'
}

# inspect_file <path> <kind>  →  hr_status<TAB>hr_value<TAB>index<TAB>level_norm
# kind = "sub" | "gamma0"
inspect_file() {
    local f="$1" kind="$2"
    local first; first=$(head -1 "$f" 2>/dev/null) || true
    [ -z "$first" ] && { printf 'unset\t0\t0\t0\n'; return; }
    local hr idx lvl
    hr=$(printf '%s' "$first" | cut -d'|' -f6)
    idx=$(printf '%s' "$first" | cut -d'|' -f7)
    if [ "$kind" = "gamma0" ]; then
        lvl=$(printf '%s' "$first" | cut -d'|' -f9)
    else
        lvl=0
    fi
    local status=set
    if [ -z "$hr" ] || [ "$hr" = '\N' ] || ! [ "$hr" -eq "$hr" ] 2>/dev/null; then
        status=missing; hr=0
    fi
    if [ -z "$idx" ] || [ "$idx" = '\N' ] || ! [ "$idx" -eq "$idx" ] 2>/dev/null; then
        idx=0
    fi
    if [ -z "$lvl" ] || [ "$lvl" = '\N' ] || ! [ "$lvl" -eq "$lvl" ] 2>/dev/null; then
        lvl=0
    fi
    printf '%s\t%s\t%s\t%s\n' "$status" "$hr" "$idx" "$lvl"
}

# Echo unique algebra labels found in DATA/sl2/ (one per file), sorted.
algebra_labels() {
    [ -d "$DATA/sl2" ] || return
    find "$DATA/sl2" -mindepth 1 -maxdepth 1 2>/dev/null | sed "s|.*/||" | sort -u
}

# Per-algebra aggregator for subgroups. Emits one TAB-separated record:
#   orders<TAB>n_files<TAB>n_rk<TAB>n_hrpos<TAB>max_idx<TAB>n_cbmf
aggregate_sub() {
    local alg="$1"
    local n_orders=0 n_files=0 n_rk=0 n_hrpos=0 mx_idx=0 n_cbmf=0
    if [ -d "$DATA/subgroups" ]; then
        while IFS= read -r d; do
            [ -d "$d" ] || continue
            n_orders=$((n_orders + 1))
            while IFS= read -r f; do
                [ -f "$f" ] || continue
                n_files=$((n_files + 1))
                rec=$(inspect_file "$f" sub)
                status=$(printf '%s' "$rec" | cut -f1)
                hrv=$(printf '%s' "$rec" | cut -f2)
                idx=$(printf '%s' "$rec" | cut -f3)
                if [ "$status" = set ]; then
                    n_rk=$((n_rk + 1))
                    [ "$hrv" -gt 0 ] 2>/dev/null && n_hrpos=$((n_hrpos + 1))
                fi
                [ "$idx" -gt "$mx_idx" ] 2>/dev/null && mx_idx="$idx"
            done < <(find "$d" -mindepth 1 -maxdepth 1 -type f 2>/dev/null)
        done < <(find "$DATA/subgroups" -mindepth 1 -maxdepth 1 -type d -name "${alg}.*" 2>/dev/null)
    fi
    if [ -d "$DATA/cbmf_sub_eigenforms" ]; then
        while IFS= read -r d; do
            [ -d "$d" ] || continue
            k=$(count_entries "$d")
            n_cbmf=$((n_cbmf + k))
        done < <(find "$DATA/cbmf_sub_eigenforms" -mindepth 1 -maxdepth 1 -type d -name "${alg}.*" 2>/dev/null)
    fi
    printf '%d\t%d\t%d\t%d\t%d\t%d\n' \
        "$n_orders" "$n_files" "$n_rk" "$n_hrpos" "$mx_idx" "$n_cbmf"
}

# Per-algebra aggregator for gamma0. Emits one TAB-separated record:
#   orders<TAB>n_files<TAB>n_rk<TAB>n_hrpos<TAB>max_idx<TAB>max_pdet<TAB>n_cbmf
aggregate_gamma0() {
    local alg="$1"
    local n_orders=0 n_files=0 n_rk=0 n_hrpos=0 mx_idx=0 mx_pdet=0 n_cbmf=0
    if [ -d "$DATA/gamma0" ]; then
        while IFS= read -r d; do
            [ -d "$d" ] || continue
            n_orders=$((n_orders + 1))
            while IFS= read -r f; do
                [ -f "$f" ] || continue
                n_files=$((n_files + 1))
                rec=$(inspect_file "$f" gamma0)
                status=$(printf '%s' "$rec" | cut -f1)
                hrv=$(printf '%s' "$rec" | cut -f2)
                idx=$(printf '%s' "$rec" | cut -f3)
                lvl=$(printf '%s' "$rec" | cut -f4)
                if [ "$status" = set ]; then
                    n_rk=$((n_rk + 1))
                    [ "$hrv" -gt 0 ] 2>/dev/null && n_hrpos=$((n_hrpos + 1))
                fi
                [ "$idx" -gt "$mx_idx" ] 2>/dev/null && mx_idx="$idx"
                [ "$lvl" -gt "$mx_pdet" ] 2>/dev/null && mx_pdet="$lvl"
            done < <(find "$d" -mindepth 1 -maxdepth 1 -type f 2>/dev/null)
        done < <(find "$DATA/gamma0" -mindepth 1 -maxdepth 1 -type d -name "${alg}.*" 2>/dev/null)
    fi
    if [ -d "$DATA/cbmf_gamma0_eigenforms" ]; then
        while IFS= read -r d; do
            [ -d "$d" ] || continue
            k=$(count_entries "$d")
            n_cbmf=$((n_cbmf + k))
        done < <(find "$DATA/cbmf_gamma0_eigenforms" -mindepth 1 -maxdepth 1 -type d -name "${alg}.*" 2>/dev/null)
    fi
    printf '%d\t%d\t%d\t%d\t%d\t%d\t%d\n' \
        "$n_orders" "$n_files" "$n_rk" "$n_hrpos" "$mx_idx" "$mx_pdet" "$n_cbmf"
}

# ----------------------------------------------------- Orders / SL2 ---

orders_total=0
sl2_present=0
# parallel arrays keyed by dim — bash-3.2-safe (no declare -A)
dim_keys=""        # space-separated, sorted asc
dim_total_csv=""   # dim:count comma list
dim_present_csv="" # dim:count comma list

dim_get() {
    # dim_get <csv> <key>  → value or 0
    local csv="$1" key="$2" pair k v
    [ -z "$csv" ] && { echo 0; return; }
    for pair in ${csv//,/ }; do
        k="${pair%%:*}"; v="${pair##*:}"
        if [ "$k" = "$key" ]; then echo "$v"; return; fi
    done
    echo 0
}

dim_inc() {
    # dim_inc <varname> <key>  — increments by 1, creating if needed
    local var="$1" key="$2"
    eval "local cur=\$${var}"
    local out="" pair k v hit=0
    if [ -n "$cur" ]; then
        for pair in ${cur//,/ }; do
            k="${pair%%:*}"; v="${pair##*:}"
            if [ "$k" = "$key" ]; then
                v=$((v + 1)); hit=1
            fi
            out="${out:+$out,}${k}:${v}"
        done
    fi
    if [ "$hit" = 0 ]; then
        out="${out:+$out,}${key}:1"
        case " $dim_keys " in
            *" $key "*) ;;
            *)
                # Intentional word-splitting: $dim_keys is the existing
                # space-separated list of dim numbers and $key is the new one.
                # shellcheck disable=SC2086
                dim_keys="$(printf '%s\n' $dim_keys $key | sort -nu | tr '\n' ' ' | sed 's/ $//')"
                ;;
        esac
    fi
    eval "${var}=\$out"
}

if [ -d "$DATA/orders" ]; then
    while IFS= read -r order_label; do
        [ -z "$order_label" ] && continue
        orders_total=$((orders_total + 1))
        dim="${order_label%%.*}"
        dim_inc dim_total_csv "$dim"
        alg=$(algebra_of "$order_label")
        if [ -f "$DATA/sl2/$alg" ]; then
            sl2_present=$((sl2_present + 1))
            dim_inc dim_present_csv "$dim"
        fi
    done < <(find "$DATA/orders" -mindepth 1 -maxdepth 1 2>/dev/null | sed "s|.*/||" | sort)
fi
orders_pct=$(pct "$sl2_present" "$orders_total")

# --------------------------------- precompute per-algebra table rows ---

sub_rows=()  # element format: alg \t orders \t subs \t rk \t hrpos \t mx_idx \t cbmf
g0_rows=()   # element format: alg \t orders \t g0s \t rk \t hrpos \t mx_idx \t mx_pdet \t cbmf

while IFS= read -r alg; do
    [ -z "$alg" ] && continue
    sub_rec=$(aggregate_sub "$alg")
    sub_rows+=("${alg}	${sub_rec}")
    g0_rec=$(aggregate_gamma0 "$alg")
    g0_rows+=("${alg}	${g0_rec}")
done < <(algebra_labels)

# --------------------------------------------------------- emit text ---

emit_text() {
    echo "DATA inventory ($DATA)"
    if [ ! -d "$DATA" ]; then
        echo "  (DATA directory does not exist — pull data with magma/scripts/pull-from-server.sh)"
        return
    fi
    echo ""
    echo "Orders / SL2 summary"
    echo "===================="
    if [ "$orders_total" -gt 0 ]; then
        printf "Total orders: %d  |  With SL2: %d  |  Coverage: %s%%\n" \
            "$orders_total" "$sl2_present" "$orders_pct"
        line=""
        for dim in $dim_keys; do
            p=$(dim_get "$dim_present_csv" "$dim")
            t=$(dim_get "$dim_total_csv" "$dim")
            line="${line}dim-${dim}: ${p}/${t}, "
        done
        line="${line%, }"
        [ -n "$line" ] && echo "[$line]"
    else
        echo "(no orders directory or no orders found)"
    fi
    echo ""

    echo "Subgroups by algebra"
    echo "===================="
    if [ "${#sub_rows[@]:-0}" -gt 0 ]; then
        printf "%-12s | %6s %6s %6s %5s %7s | %6s %6s\n" \
            "sl2_label" "orders" "subs" "rk%" "hr>0" "mx_idx" "cbmf_s" "cbmf%"
        for row in ${sub_rows[@]+"${sub_rows[@]}"}; do
            alg=$(printf '%s' "$row" | cut -f1)
            ord=$(printf '%s' "$row" | cut -f2)
            tot=$(printf '%s' "$row" | cut -f3)
            rk=$(printf '%s' "$row" | cut -f4)
            hrp=$(printf '%s' "$row" | cut -f5)
            mxi=$(printf '%s' "$row" | cut -f6)
            cbm=$(printf '%s' "$row" | cut -f7)
            rk_pct=$(pct "$rk" "$tot")
            cbmf_pct_v=$(pct "$cbm" "$hrp")
            mxi_disp="$mxi"; [ "$mxi" -eq 0 ] 2>/dev/null && mxi_disp="-"
            printf "%-12s | %6d %6d %5s%% %5d %7s | %6d %6s\n" \
                "$alg" "$ord" "$tot" "$rk_pct" "$hrp" "$mxi_disp" "$cbm" "${cbmf_pct_v}%"
        done
    else
        echo "(no sl2/ labels found — nothing to aggregate)"
    fi
    echo ""

    echo "Gamma0 by algebra"
    echo "================="
    if [ "${#g0_rows[@]:-0}" -gt 0 ]; then
        printf "%-12s | %6s %6s %6s %6s %5s %7s | %6s %6s\n" \
            "sl2_label" "orders" "g0s" "g0_pdt" "g0_idx" "rk%" "hr>0" "cbmf_g" "cbmf%"
        for row in ${g0_rows[@]+"${g0_rows[@]}"}; do
            alg=$(printf '%s' "$row" | cut -f1)
            ord=$(printf '%s' "$row" | cut -f2)
            tot=$(printf '%s' "$row" | cut -f3)
            rk=$(printf '%s' "$row" | cut -f4)
            hrp=$(printf '%s' "$row" | cut -f5)
            mxi=$(printf '%s' "$row" | cut -f6)
            mxp=$(printf '%s' "$row" | cut -f7)
            cbm=$(printf '%s' "$row" | cut -f8)
            rk_pct=$(pct "$rk" "$tot")
            cbmf_pct_v=$(pct "$cbm" "$hrp")
            mxi_disp="$mxi"; [ "$mxi" -eq 0 ] 2>/dev/null && mxi_disp="-"
            mxp_disp="$mxp"; [ "$mxp" -eq 0 ] 2>/dev/null && mxp_disp="-"
            printf "%-12s | %6d %6d %6s %6s %4s%% %5d | %6d %6s\n" \
                "$alg" "$ord" "$tot" "$mxp_disp" "$mxi_disp" "$rk_pct" "$hrp" "$cbm" "${cbmf_pct_v}%"
        done
    else
        echo "(no sl2/ labels found — nothing to aggregate)"
    fi
}

# --------------------------------------------------------- emit json ---

json_str() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }

emit_json_out() {
    printf '{\n'
    printf '  "data_dir": "%s",\n' "$(json_str "$DATA")"
    printf '  "data_dir_exists": %s,\n' "$([ -d "$DATA" ] && echo true || echo false)"

    printf '  "orders_summary": {\n'
    printf '    "total": %d,\n' "$orders_total"
    printf '    "with_sl2": %d,\n' "$sl2_present"
    if [ "$orders_total" -gt 0 ]; then
        printf '    "coverage_pct": %s,\n' "$orders_pct"
    else
        printf '    "coverage_pct": null,\n'
    fi
    printf '    "by_dim": {'
    first=1
    for dim in $dim_keys; do
        [ "$first" = 1 ] || printf ', '
        first=0
        p=$(dim_get "$dim_present_csv" "$dim")
        t=$(dim_get "$dim_total_csv" "$dim")
        printf '"%s": {"with_sl2": %d, "total": %d}' "$dim" "$p" "$t"
    done
    printf '}\n'
    printf '  },\n'

    printf '  "subgroups_table": ['
    first=1
    for row in ${sub_rows[@]+"${sub_rows[@]}"}; do
        [ "$first" = 1 ] || printf ','
        first=0
        alg=$(printf '%s' "$row" | cut -f1)
        ord=$(printf '%s' "$row" | cut -f2)
        tot=$(printf '%s' "$row" | cut -f3)
        rk=$(printf '%s' "$row" | cut -f4)
        hrp=$(printf '%s' "$row" | cut -f5)
        mxi=$(printf '%s' "$row" | cut -f6)
        cbm=$(printf '%s' "$row" | cut -f7)
        rkp=$(pct "$rk" "$tot"); cbp=$(pct "$cbm" "$hrp")
        [ "$rkp" = "-" ] && rkp=null
        [ "$cbp" = "-" ] && cbp=null
        printf '\n    {"sl2_label":"%s","orders_count":%d,"subgroups_count":%d,"ranks_pct":%s,"hr_pos":%d,"max_index":%d,"cbmf_sub_count":%d,"cbmf_pct":%s}' \
            "$(json_str "$alg")" "$ord" "$tot" "$rkp" "$hrp" "$mxi" "$cbm" "$cbp"
    done
    [ "$first" = 0 ] && printf '\n  '
    printf '],\n'

    printf '  "gamma0_table": ['
    first=1
    for row in ${g0_rows[@]+"${g0_rows[@]}"}; do
        [ "$first" = 1 ] || printf ','
        first=0
        alg=$(printf '%s' "$row" | cut -f1)
        ord=$(printf '%s' "$row" | cut -f2)
        tot=$(printf '%s' "$row" | cut -f3)
        rk=$(printf '%s' "$row" | cut -f4)
        hrp=$(printf '%s' "$row" | cut -f5)
        mxi=$(printf '%s' "$row" | cut -f6)
        mxp=$(printf '%s' "$row" | cut -f7)
        cbm=$(printf '%s' "$row" | cut -f8)
        rkp=$(pct "$rk" "$tot"); cbp=$(pct "$cbm" "$hrp")
        [ "$rkp" = "-" ] && rkp=null
        [ "$cbp" = "-" ] && cbp=null
        printf '\n    {"sl2_label":"%s","orders_count":%d,"gamma0_count":%d,"ranks_pct":%s,"hr_pos":%d,"max_index":%d,"max_pdet":%d,"cbmf_gamma0_count":%d,"cbmf_pct":%s}' \
            "$(json_str "$alg")" "$ord" "$tot" "$rkp" "$hrp" "$mxi" "$mxp" "$cbm" "$cbp"
    done
    [ "$first" = 0 ] && printf '\n  '
    printf ']\n'

    printf '}\n'
}

if [ "$emit_json" = 1 ]; then
    emit_json_out
else
    emit_text
fi
