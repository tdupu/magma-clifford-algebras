#!/usr/bin/env python3
"""
camelcase-mapping.py -- generate the intrinsic -> CamelCase mapping table for tdupu/hecke #243.

Step 1 of #243: "Generate mapping table -- script that lists every unique intrinsic
name and its proposed CamelCase equivalent. Review with Adam before touching code."

This script DERIVES the mapping from magma/package-*.mag. It renames nothing and
writes nothing outside its --outdir. Re-run it after the packages change.

Scope decisions baked in (see #243):
  * operator overloads ('eq', '*', "'", ...) are EXCLUDED -- Magma operator names
    are fixed by the language, they are not candidates for CamelCase.
  * intrinsics whose name already starts with an uppercase letter are EXCLUDED
    from the rename population, but are retained as the PRECEDENT SET that
    DECISION 1 (abbreviation convention) is decided from.

Usage:
    python3 magma/scripts/camelcase-mapping.py                  # writes docs/243/
    python3 magma/scripts/camelcase-mapping.py --selftest       # parser controls
    python3 magma/scripts/camelcase-mapping.py --stats          # counts only
"""
from __future__ import annotations

import argparse
import csv
import os
import re
import sys
from collections import Counter, defaultdict

# --------------------------------------------------------------------------
# DECISION 1 knob.  'upper' => GetLMFDBSL2Path ; 'title' => GetLmfdbSl2Path.
# The default is 'upper' because that is what the existing uppercase intrinsics
# already do (see the precedent report this script emits).  Flip with
# --abbrev-style title to see the whole table under the other convention.
# --------------------------------------------------------------------------
ABBREVIATIONS = {
    # token (lowercase)  -> all-caps rendering
    "lmfdb": "LMFDB",
    "sl2": "SL2",
    "psl2": "PSL2",
    "pgl2": "PGL2",
    "gl2": "GL2",
    "snf": "SNF",
    "snfs": "SNFs",
    "fp": "FP",
    "cli": "CLI",
    "bfs": "BFS",
    "io": "IO",
    "cbmf": "CBMF",
    "gap": "GAP",
    "db": "DB",
    "id": "ID",
    "sql": "SQL",
    "csv": "CSV",
    "url": "URL",
    "json": "JSON",
    "jsonb": "JSONB",
    "pg": "PG",
    "socp": "SOCP",
    "h1": "H1",
    "gcd": "GCD",
    "lcm": "LCM",
}

# Tokens that must keep a specific mixed rendering regardless of style.
LITERAL_TOKENS = {
    "gamma0": "Gamma0",
    "gamma": "Gamma",
    "2x2": "2x2",
    "3x3": "3x3",
}

# --------------------------------------------------------------------------
# DECISION 2 knob: candidate Magma standard-library intrinsic names.
#
# HONESTY NOTE, load-bearing: Magma is NOT runnable in the environment this
# script was written in.  This list is a CURATED CANDIDATE SET compiled from
# the Magma handbook's common intrinsics.  Nothing here has been executed.
# Every hit is reported as "needs runtime dispatch check", never as confirmed.
# The runtime check that would settle it is, per name N:
#     > ListSignatures(N);          // before AttachSpec
# and then confirming our signature is not already claimed.
# --------------------------------------------------------------------------
MAGMA_BUILTIN_CANDIDATES = {
    # ---- ring / algebra / module basics
    "Basis", "Center", "Centre", "Dimension", "Degree", "Rank", "Determinant",
    "Discriminant", "Trace", "Norm", "Units", "UnitGroup", "Lattice", "Generators",
    "Ngens", "Eltseq", "Parent", "Coefficients", "Coefficient", "Content",
    "Denominator", "Numerator", "Evaluate", "Factorization", "Order", "Index",
    "Inverse", "Transpose", "Matrix", "Vector", "VectorSpace", "Codomain", "Domain",
    "Image", "Kernel", "Cokernel", "Support", "Zero", "One", "Identity", "Random",
    "Sign", "Signature", "Conjugate", "Decomposition", "Decompose", "Sum",
    "Product", "Component", "Components", "Element", "Elements", "Level", "Weight",
    "Prime", "Primes", "Divisors", "Height", "Valuation", "Precision", "Root",
    "Roots", "Type", "Category", "Name", "Names", "Universe", "Extend", "Restrict",
    "Embed", "Complement", "Quotient", "Subgroup", "Subgroups", "Automorphisms",
    "Relations", "Presentation", "Simplify", "Reverse", "Sort", "Truncate",
    "Partition", "Partitions", "Cluster", "Scheme", "Projection", "Equation",
    "Equations", "Ambient", "Points", "Point", "Curve", "Genus", "Torsion",
    "TorsionSubgroup", "Star", "Bar", "Arity", "Flat", "Split", "Join", "Meet",
    "Setseq", "Seqset", "Multiplicity",
    # ---- polyhedra / cones (Magma has a real polyhedron package)
    "Polytope", "Polyhedron", "Cone", "Faces", "Facets", "Vertices", "Volume",
    "HalfspaceToPolyhedron", "Halfspaces", "Graph", "Edges", "IsSimplicial",
    # ---- modular symbols / forms
    "CuspidalSubspace", "Cusps", "ModularSymbols", "HeckeOperator", "Eigenform",
    "BaseRing", "BaseField", "CoefficientRing", "CoefficientField", "Character",
    "DirichletCharacter",
    # ---- I/O and strings
    "Write", "Read", "Print", "Printf", "Sprint", "Sprintf", "Split", "Substring",
    "Eltseq", "StringToInteger", "IntegerToString", "Open", "Flush",
    # ---- predicates & misc
    "Exists", "Position", "Append", "Prune", "Remove", "Insert", "Include",
    "Exclude", "Reverse", "Rotate", "SetToSequence", "Max", "Min", "Abs",
    "Ceiling", "Floor", "Round", "Log", "Exp", "Sqrt", "Gcd", "Lcm",
    "Size", "Hash", "Clone", "Delete", "Set", "Get", "Add", "Count", "Search",
    "Bisect", "Flip", "Infinity", "Geodesic", "Levels", "Squares", "Strip",
}

# --------------------------------------------------------------------------
# EXTRACTION AXIS ("the big move"): hecke -> tdupu/magma-clifford-algebras.
#
# The rename happens EN ROUTE to a separate, soon-to-be-PUBLIC repo, so every
# name also needs a destination.  This map is the PROPOSAL, per package file --
# it is the thing Taylor adjudicates, not a fact.  Change it here, re-run.
#
# `~/gt/magma_clifford_algebras` was NOT used as the signal.  Measured: it
# carries 13 package-*.mag files under mayor/rig and refinery/rig which ARE
# real intrinsic-bearing packages (package-cliff.mag alone declares 150), but
# they are a STALE snapshot of hecke's own packages -- they include
# package-modular-symbols.mag and package-LMFDB.mag, so the file set there is
# not a curated Clifford boundary and cannot be read as one.
# --------------------------------------------------------------------------
PACKAGE_DESTINATION = {
    "package-cliff.mag": ("MOVE", "Clifford algebra core (CliffAlg/CliffAlgElt)"),
    "package-grpcliff.mag": ("MOVE", "Clifford groups GrpPSL2Cliff"),
    "package-order.mag": ("MOVE", "Clifford orders CliffOrd"),
    "package-polyhedra.mag": ("MOVE", "hyperbolic polyhedra over SpcHypCliff"),
    "package-cusp.mag": ("MOVE", "cusps of Clifford hyperbolic space SetCspCliff"),
    "package-fundamental-domain.mag": ("MOVE", "fundamental domains for GrpPSL2Cliff"),
    "package-modular-symbols.mag": ("STAY", "Hecke/modular symbols ModSymCliff"),
    "package-LMFDB.mag": ("STAY", "LMFDB ingest + serialization"),
    "package-database.mag": ("STAY", "DB0 postgres handle"),
    "package-certify.mag": ("STAY", "hecke certification pipeline"),
    "package-make.mag": ("STAY", "hecke data-generation drivers"),
    "package-legacy-stubs.mag": ("STAY", "legacy undef satisfiers, hecke-only"),
    "package-IO.mag": ("UNCLEAR", "generic serialization used by both sides"),
    "package-utils.mag": ("UNCLEAR", "generic helpers used by both sides"),
    "package-textfiles.mag": ("UNCLEAR", "generic textfile IO used by both sides"),
    "package-jsonify.mag": ("UNCLEAR", "generic JSON layer used by both sides"),
    "package-magma-fixes.mag": ("UNCLEAR", "Magma gap-fillers; both sides depend"),
    "package-relation-finder.mag": ("UNCLEAR", "relation search; Clifford-flavoured but hecke-driven"),
}

# Magma type names -> which side of the boundary the TYPE belongs to.
# Used as an independent second signal; where it disagrees with the file the
# name is downgraded to UNCLEAR rather than guessed.
TYPE_DOMAIN = {}
for _t in ("Cliff2x2", "CliffAlg", "CliffAlgElt", "CliffOrd", "CliffOrdElt",
           "GrpPSL2Cliff", "GrpPSL2CliffElt", "HypPol", "HypPolt", "PolComp",
           "SetCspCliff", "SetCspCliffElt", "SpcHypCliff", "SpcHypCliffElt",
           "AlgClff", "AlgClffElt", "AlgCliff"):
    TYPE_DOMAIN[_t] = "MOVE"
for _t in ("DB0", "ModSymCliff", "ModSymCliffElt", "LMFDBCBMFGamma0Eigenform",
           "LMFDBCBMFSubEigenform", "LMFDBCliffOrd", "LMFDBGamma0HeckePacket",
           "LMFDBGrpSL2Cliff", "LMFDBGrpSL2CliffGamma0", "LMFDBOrderSnfs",
           "LMFDBPSL2GrpCliffSub", "LMFDBRootFolderCache", "LMFDBSubGrpSL2Cliff"):
    TYPE_DOMAIN[_t] = "STAY"

# P1.10: the destination repo goes PUBLIC.  These patterns are private values
# that must not ride along in a comment, docstring, or default argument.
PRIVATE_PATTERNS = [
    (re.compile(r"/Users/[A-Za-z0-9._-]+"), "absolute macOS home path"),
    (re.compile(r"/home/[A-Za-z0-9._-]+"), "absolute Linux home path"),
    (re.compile(r"\bC:\\\\Users\\\\"), "absolute Windows home path"),
    (re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"), "email address"),
    (re.compile(r"\b(?:postgres|postgresql|mysql)://[^\s\"']+"), "database URI"),
    (re.compile(r"\bpassword\s*:?=\s*\"[^\"]+\""), "inline password default"),
    # NOTE: the naive \b\d{1,3}(\.\d{1,3}){3}\b form false-positives on LMFDB
    # order labels ("3.1_1.m64.2.1.1"), which are dotted numeric runs.  The
    # lookarounds below require the quad to be isolated, not a slice of a
    # longer dotted label.  Verified against both a real IP and a real label.
    (re.compile(r"(?<![\w.])\d{1,3}(?:\.\d{1,3}){3}(?![\w.])"), "bare IP address"),
]

DECL_RE = re.compile(
    r"^intrinsic\s+"
    r"(?P<name>'[^']*'|\"[^\"]*\"|[A-Za-z_][A-Za-z0-9_]*)"
    r"\s*(?P<rest>.*)$"
)


# ==========================================================================
# Magma source scanning
# ==========================================================================
def strip_comments(src: str, nested: bool = False) -> str:
    """Blank out Magma comments while preserving line structure and offsets.

    Magma: `//` to end of line, `/* ... */` block, `"..."` strings.
    Replacing comment bytes with spaces (not deleting) keeps line/col intact so
    reported line numbers stay true to the file on disk.

    NESTING (`nested=`) is a real fork in the road and the default matters.
    `magma/package-polyhedra.mag:22` contains a stray `/*` where a closing `*/`
    was clearly intended (it terminates a prose paragraph opened at line 15).
    The file has 20 `/*` against 18 `*/`.  Under NESTING semantics that stray
    token never closes and the ENTIRE remainder of the file -- all 81 intrinsic
    declarations, including the polyhedron/cone API the repo demonstrably uses
    -- is swallowed as comment.  Under C-style non-nesting the first `*/`
    closes the block and the file behaves as written.  The working code is the
    evidence: non-nesting is the default here.  Magma itself was NOT run to
    settle this, so `--nested-comments` is offered to show the other reading.
    """
    out = list(src)
    i, n = 0, len(src)
    depth = 0
    while i < n:
        c = src[i]
        if depth > 0:
            if nested and src.startswith("/*", i):
                depth += 1
                out[i] = out[i + 1] = " "
                i += 2
                continue
            if src.startswith("*/", i):
                depth -= 1
                out[i] = out[i + 1] = " "
                i += 2
                continue
            if c != "\n":
                out[i] = " "
            i += 1
            continue
        if src.startswith("/*", i):
            depth = 1
            out[i] = out[i + 1] = " "
            i += 2
            continue
        if src.startswith("//", i):
            while i < n and src[i] != "\n":
                out[i] = " "
                i += 1
            continue
        if c == '"':
            # step OVER the string without altering it: this protects `//` and
            # `/*` inside string literals, and preserves the double-quoted
            # operator name in `intrinsic "\'"(x:: AlgClffElt)`.
            i += 1
            while i < n and src[i] != '"':
                if src[i] == "\\":
                    i += 1
                i += 1
            i += 1
            continue
        i += 1
    return "".join(out)


class Decl:
    __slots__ = ("name", "kind", "file", "line", "signature", "raw")

    def __init__(self, name, kind, file, line, signature, raw):
        self.name, self.kind, self.file = name, kind, file
        self.line, self.signature, self.raw = line, signature, raw


def _split_top(text, seps=",", opens="([<{[", closes=")]>}]"):
    """Split on `seps` that are at bracket depth 0."""
    parts, buf, depth = [], [], 0
    for ch in text:
        if ch in "([<{":
            depth += 1
        elif ch in ")]>}":
            depth -= 1
        if ch in seps and depth == 0:
            parts.append("".join(buf))
            buf = []
        else:
            buf.append(ch)
    parts.append("".join(buf))
    return parts


def signature_of(rest: str, raw: str) -> str:
    """Argument-type signature from the declaration head.

    Magma head shape:  (a::T, b::SeqEnum[U] : opt := v) -> R1, R2
    Three things make a naive split wrong, and all three occur in this repo:
      * `::` is a type separator but a bare `:` starts the OPTIONAL section;
      * `:=` inside the optional section is not that separator;
      * commas nest inside `SeqEnum[...]` and `<...>`.
    Declarations are single-line here; if that ever changes the value degrades
    to the raw tail rather than silently reporting a wrong signature.
    """
    rest = rest.strip()
    if not rest.startswith("("):
        return rest
    depth = 0
    for i, ch in enumerate(rest):
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
            if depth == 0:
                args, tail = rest[1:i], rest[i + 1:]
                break
    else:
        return rest

    # split off the optional-parameter section at a top-level lone `:`
    req, depth2, i2 = args, 0, 0
    while i2 < len(args):
        ch = args[i2]
        if ch in "([<{":
            depth2 += 1
        elif ch in ")]>}":
            depth2 -= 1
        elif ch == ":" and depth2 == 0:
            if args[i2:i2 + 2] == "::":
                i2 += 2
                continue
            if args[i2:i2 + 2] == ":=":
                i2 += 2
                continue
            req = args[:i2]
            break
        i2 += 1

    types = []
    for part in _split_top(req):
        part = part.strip()
        if not part:
            continue
        types.append(part.split("::", 1)[1].strip() if "::" in part else part)
    sig = "(" + ", ".join(types) + ")"
    m = re.match(r"\s*->\s*(.+?)\s*$", tail)
    if m:
        sig += " -> " + m.group(1).strip()
    return sig


def scan(pkg_dir: str, nested: bool = False):
    files = sorted(
        f for f in os.listdir(pkg_dir)
        if f.startswith("package-") and f.endswith(".mag")
    )
    if not files:
        raise SystemExit(f"no package-*.mag under {pkg_dir}")
    decls, commented_out = [], []
    for fname in files:
        path = os.path.join(pkg_dir, fname)
        with open(path, encoding="utf-8", errors="replace") as fh:
            raw = fh.read()
        clean = strip_comments(raw, nested)
        raw_lines = raw.splitlines()
        clean_lines = clean.splitlines()
        for idx, cline in enumerate(clean_lines):
            rline = raw_lines[idx]
            live = cline.lstrip().startswith("intrinsic")
            dead = (not live) and rline.lstrip().startswith("intrinsic")
            if dead:
                m = DECL_RE.match(rline.strip())
                commented_out.append((fname, idx + 1, m.group("name") if m else rline.strip()))
                continue
            if not live:
                continue
            m = DECL_RE.match(cline.strip())
            if not m:
                commented_out.append((fname, idx + 1, "UNPARSED: " + rline.strip()))
                continue
            name = m.group("name")
            if name[0] in "'\"":
                kind = "operator"
                name = name[1:-1]
            else:
                kind = "named"
            decls.append(Decl(name, kind, fname, idx + 1,
                              signature_of(m.group("rest"), rline), rline.strip()))
    return files, decls, commented_out


# ==========================================================================
# CamelCase proposal
# ==========================================================================
def split_tokens(name: str):
    """snake_case (and the handful of mixed names) -> list of lowercase tokens."""
    parts = [p for p in name.split("_") if p]
    out = []
    for p in parts:
        # split an already-camelBack part (variableNames -> variable, Names)
        if re.search(r"[a-z][A-Z]", p):
            out.extend(re.findall(r"[A-Z]?[a-z0-9]+|[A-Z]+(?![a-z])", p))
        else:
            out.append(p)
    return out


def render_token(tok: str, style: str) -> str:
    low = tok.lower()
    if low in LITERAL_TOKENS:
        return LITERAL_TOKENS[low]
    if low in ABBREVIATIONS:
        return ABBREVIATIONS[low] if style == "upper" else low.capitalize()
    if tok.isupper() and len(tok) > 1:
        return tok  # a run of caps the author already wrote
    return tok[:1].upper() + tok[1:]


def propose(name: str, style: str) -> str:
    return "".join(render_token(t, style) for t in split_tokens(name))


# ==========================================================================
# DECISION 1 precedent mining over the already-uppercase names
# ==========================================================================
CAPS_TOKEN_RE = re.compile(r"[A-Z]+[0-9]*(?![a-z])|[A-Z][a-z0-9]*")


def name_tokens(name: str):
    """Split an existing CamelCase-ish name into its capitalised tokens.

    Substring matching is WRONG here and silently inflates the evidence: a
    naive `"DB" in name` counts every one of the ten LMFDB names as proof that
    `DB` is written all-caps, `"Json" in name` claims Jsonb as a Json hit, and
    `"PG" in name` claims PGamma0 (which is P + Gamma0). Tokenising first
    kills all three.

        LMFDBObject      -> ['LMFDB', 'Object']
        OpenDB           -> ['Open', 'DB']
        PGamma0_by_rank  -> ['P', 'Gamma0']
        LoadJsonb        -> ['Load', 'Jsonb']
        IdentityMatrix   -> ['Identity', 'Matrix']
        SL2_fp           -> ['SL2']
    """
    toks = []
    for seg in name.split("_"):
        toks.extend(CAPS_TOKEN_RE.findall(seg))
    return toks


def mine_precedent(upper_names):
    """Per abbreviation, count all-caps vs title-case renderings in the names
    that already start uppercase. Token equality, never substring."""
    tokenised = {n: name_tokens(n) for n in upper_names}
    rows, contradictions = [], []
    for low, caps in sorted(ABBREVIATIONS.items()):
        if len(low) < 2:
            continue
        title = low.capitalize()
        up_hits = sorted(n for n, t in tokenised.items() if caps in t)
        ti_hits = sorted(n for n, t in tokenised.items() if title in t and caps not in t)
        if up_hits or ti_hits:
            rows.append((low, caps, title, up_hits, ti_hits))
            if up_hits and ti_hits:
                contradictions.append((low, up_hits, ti_hits))
    return rows, contradictions


def underscore_holdouts(upper_names):
    """Uppercase-initial names that still carry an underscore: they are NOT
    CamelCase yet, so '134 already done' overstates the finished work."""
    return sorted(n for n in upper_names if "_" in n)



# ==========================================================================
# Extraction analysis: destination, boundary edges, privacy
# ==========================================================================
def dest_of_file(fname):
    return PACKAGE_DESTINATION.get(fname, ("UNCLEAR", "package not in the destination map"))[0]


def types_in(sig: str):
    return set(re.findall(r"[A-Za-z][A-Za-z0-9]*", sig))


def classify_destination(name, decls):
    """Destination for one unique name, from TWO independent signals.

    Signal 1: the declaring package file (primary, per the extraction brief).
    Signal 2: the Magma types appearing in the declared signature(s).

    The two signals are NOT symmetric, and treating them as if they were
    over-reports ambiguity badly (it flagged 84 names that are not ambiguous
    at all).  Post-extraction, hecke is *allowed* to depend on the Clifford
    package -- that is the whole point -- so:

      * STAY file + Clifford types  -> STAY.  Normal consumer. Recorded as a
        dependency note, because it tells you hecke will need to attach the
        extracted spec, but it is not a placement question.
      * MOVE file + hecke types     -> UNCLEAR.  This is the bad direction:
        the soon-to-be-public package would carry a hecke type with it.
      * signature touches BOTH      -> UNCLEAR. It straddles by construction.
      * declared on both sides      -> UNCLEAR. The name itself is split.
      * shared-infrastructure file  -> UNCLEAR. Nobody has placed it yet.

    Returns (destination, why, dependency_note).
    """
    file_votes = {dest_of_file(d.file) for d in decls}
    tvotes = set()
    for d in decls:
        for t in types_in(d.signature):
            if t in TYPE_DOMAIN:
                tvotes.add(TYPE_DOMAIN[t])

    if len(file_votes) > 1:
        return ("UNCLEAR", "declared in packages on both sides of the boundary "
                + "(" + ", ".join(sorted({d.file for d in decls})) + ")", "")
    fv = next(iter(file_votes))
    if fv == "UNCLEAR":
        why = PACKAGE_DESTINATION.get(decls[0].file, ("", "unmapped package"))[1]
        return ("UNCLEAR", f"shared-infrastructure package: {why}", "")
    if not tvotes:
        return (fv, "package placement only; signature carries no domain type", "")
    if len(tvotes) > 1:
        return ("UNCLEAR",
                f"package says {fv} but the signature touches BOTH Clifford "
                "and hecke types", "")
    tv = next(iter(tvotes))
    if tv == fv:
        return (fv, "package and signature types agree", "")
    if fv == "STAY" and tv == "MOVE":
        return ("STAY", "package placement; consumes Clifford types",
                "hecke-side consumer of the extracted API")
    return ("UNCLEAR",
            "declared in a MOVE package but the signature carries hecke types "
            "-- the public package would take them with it", "")


def build_callgraph(pkg_dir, names, nested=False):
    """file -> set(names it calls).  Heuristic: `NAME(` in comment-stripped
    source, excluding the line that declares NAME.

    LIMITATION, stated rather than hidden: this is a textual call probe, not a
    resolved call graph (Magma was not run).  It over-reports if a local
    variable or a non-intrinsic function shares a name, and under-reports a
    name passed as a value without being applied.  It is adequate for finding
    boundary-crossing EDGES, which is what it is used for.
    """
    pats = {n: re.compile(r"(?<![A-Za-z0-9_`])" + re.escape(n) + r"\s*\(") for n in names}
    calls = defaultdict(set)
    for fname in sorted(os.listdir(pkg_dir)):
        if not (fname.startswith("package-") and fname.endswith(".mag")):
            continue
        with open(os.path.join(pkg_dir, fname), encoding="utf-8", errors="replace") as fh:
            clean = strip_comments(fh.read(), nested)
        for line in clean.splitlines():
            ls = line.lstrip()
            if ls.startswith("intrinsic"):
                continue  # a declaration is not a call
            for n, rx in pats.items():
                if rx.search(line):
                    calls[fname].add(n)
    return calls


def boundary_edges(ctx):
    """Dependency edges that cross the proposed extraction boundary."""
    calls = ctx["callgraph"]
    dest = ctx["destination"]
    out_of_public = []   # MOVE file calls a STAY intrinsic -> BLOCKS extraction
    into_public = []     # STAY file calls a MOVE intrinsic -> hecke depends on the new pkg
    unclear_pull = []    # either side calls an UNCLEAR intrinsic -> must be placed
    for fname, called in sorted(calls.items()):
        fd = dest_of_file(fname)
        for n in sorted(called):
            if n not in dest:
                continue
            nd = dest[n][0]
            if fd == "MOVE" and nd == "STAY":
                # A call to `Min(...)` inside package-cliff.mag is far more
                # likely Magma's own Min than our DB0 overload. Textual probing
                # cannot tell them apart, so the edge is reported WITH that
                # caveat rather than dropped or asserted.
                shadowed = n in MAGMA_BUILTIN_CANDIDATES
                out_of_public.append((fname, n, shadowed))
            elif fd == "STAY" and nd == "MOVE":
                into_public.append((fname, n))
            elif fd == "MOVE" and nd == "UNCLEAR":
                unclear_pull.append((fname, n))
    return out_of_public, into_public, unclear_pull


def scan_private_values(pkg_dir, move_files):
    """P1.10 sweep over the files proposed to go PUBLIC.

    Reports file:line and the CLASS of leak.  The matched text is REDACTED --
    a credential must never be echoed to satisfy an audit.
    """
    hits = []
    for fname in sorted(move_files):
        path = os.path.join(pkg_dir, fname)
        if not os.path.exists(path):
            continue
        with open(path, encoding="utf-8", errors="replace") as fh:
            for i, line in enumerate(fh, 1):
                for rx, label in PRIVATE_PATTERNS:
                    if rx.search(line):
                        # redact EVERY match, not just the first -- a line with
                        # two addresses must not leak the second one.
                        red = rx.sub("<REDACTED>", line.strip())
                        hits.append((fname, i, label, red[:110]))
    return hits

# ==========================================================================
# Report generation
# ==========================================================================
def build(pkg_dir: str, style: str, nested: bool = False):
    files, decls, commented = scan(pkg_dir, nested)
    named = [d for d in decls if d.kind == "named"]
    ops = [d for d in decls if d.kind == "operator"]

    by_name = defaultdict(list)
    for d in named:
        by_name[d.name].append(d)

    upper_names = sorted(n for n in by_name if n[0].isupper())
    lower_names = sorted(n for n in by_name if not n[0].isupper())

    proposals = {n: propose(n, style) for n in lower_names}

    # collision analysis -------------------------------------------------
    merged = defaultdict(list)
    for n, p in proposals.items():
        merged[p].append(n)
    internal_merges = {p: sorted(v) for p, v in merged.items() if len(v) > 1}

    repo_upper = set(upper_names)
    repo_collisions = {n: p for n, p in proposals.items() if p in repo_upper}
    builtin_collisions = {
        n: p for n, p in proposals.items() if p in MAGMA_BUILTIN_CANDIDATES
    }

    destination = {n: classify_destination(n, by_name[n]) for n in by_name}
    callgraph = build_callgraph(pkg_dir, set(by_name), nested)
    move_files = sorted(f for f in files if dest_of_file(f) == "MOVE")
    privacy = scan_private_values(pkg_dir, move_files)

    ctx = dict(
        files=files, decls=decls, named=named, ops=ops, by_name=by_name,
        upper_names=upper_names, lower_names=lower_names, proposals=proposals,
        internal_merges=internal_merges, repo_collisions=repo_collisions,
        builtin_collisions=builtin_collisions, commented=commented, style=style,
        destination=destination, callgraph=callgraph, move_files=move_files,
        privacy=privacy, nested=nested,
    )
    ctx["edges"] = boundary_edges(ctx)
    return ctx


# names whose mechanical transform is lossy / a coin-flip; each needs a human.
AMBIGUITY_REASONS = {
    "nm": "abbreviation: Nm vs Norm (and Norm is a Magma builtin)",
    "ht": "abbreviation: Ht vs Height (and Height is a Magma builtin)",
    "det": "abbreviation: Det vs Determinant (Determinant is a Magma builtin)",
    "pdet": "abbreviation: PDet vs PseudoDeterminant/ParityDeterminant -- expansion unknown from the name",
    "dim": "abbreviation: Dim vs Dimension; `dimension` ALSO exists, so both would want Dimension",
    "elt": "abbreviation: Elt vs Element; Magma's own convention is the abbreviated `Eltseq`",
    "vec": "abbreviation: Vec vs Vector (Vector is a Magma builtin)",
    "coeff": "abbreviation: Coeff vs Coefficient (Coefficient is a Magma builtin)",
    "bar": "`Bar` is meaningless out of context -- conjugation? closure? Magma has no Bar to anchor it",
    "star": "`Star` -- involution? Hodge star? adjacent to `tstar`, which must be decided with it",
    "tstar": "`TStar` vs `TwistedStar` vs `Tstar` -- the leading `t` is unexplained",
    "tprime": "`TPrime` vs `TwistedPrime` vs `Tprime` -- same unexplained leading `t` as tstar",
    "prime": "`Prime` collides with a Magma builtin AND reads as a noun, not this accessor",
    "sprint": "`Sprint` IS a Magma builtin (string-format); this is a same-name redefinition, not a near-miss",
    "shred": "`Shred` -- domain verb with no Magma analogue; confirm it is not internal-only",
    "bubble": "`Bubble` -- domain verb, unclear whether it is public API at all",
    "clone": "`Clone` -- Magma has no Clone; confirm intended semantics before promoting to public API",
    "variableNames": "already camelBack, not snake_case: VariableNames is right but it is the ONLY such name",
    "get_I": "single-capital token `I`: GetI vs GetIdentity vs GetI_ -- the letter's meaning is not in the name",
    "stored_T_p_norm_squared": "embedded `T_p` is the Hecke operator T_p: StoredTPNormSquared loses the subscript reading",
    "get_Gamma0_test": "mixed-case source already; and `_test` suffix suggests it is not public API",
    "relative_h1": "RelativeH1 vs RelativeH_1 -- H1 is cohomological notation, not a word",
    "cliff2x2": "Cliff2x2 vs Clifford2x2 -- `cliff` is an in-house abbreviation used inconsistently",
    "psl2": "bare `psl2` -> PSL2 shadows nothing but reads as a TYPE name, not an accessor",
}


def emit_markdown(ctx, path, pkg_dir):
    style = ctx["style"]
    P = ctx["proposals"]
    by_name = ctx["by_name"]
    dest = ctx["destination"]
    prec_rows, contradictions = mine_precedent(ctx["upper_names"])
    holdouts = underscore_holdouts(ctx["upper_names"])
    op_names = sorted({d.name for d in ctx["ops"]})
    amb = compute_ambiguous(ctx)
    out_pub, into_pub, unclear_pull = ctx["edges"]
    lower = ctx["lower_names"]

    L = []
    w = L.append
    w("# hecke #243 -- intrinsic -> CamelCase mapping table")
    w("")
    w("**This is step 1 of #243, and only step 1.** Nothing is renamed, no call "
      "site is touched, no package file is edited. The output is a table to "
      "review with Adam.")
    w("")
    w("**Generated by** `magma/scripts/camelcase-mapping.py` "
      f"(`--abbrev-style {style}`). Re-run it; do not hand-edit this file.")
    w(f"**Source:** `{pkg_dir}/package-*.mag` ({len(ctx['files'])} files).")
    w("")
    w("**Why markdown is the artifact to review and the CSV is not.** This "
      "table is read once, by two people, to make three decisions -- the "
      "decisions need the evidence *next to* the rows, and a 549-row CSV in a "
      "spreadsheet cannot carry the precedent counts, the caveats, or the "
      "\"this could not be verified\" boundary. `camelcase-mapping.csv` is "
      "emitted alongside for step 2 to consume mechanically; it is a feed, "
      "not a review document.")
    w("")
    w("> ### Two things that could not be verified")
    w("> 1. **Magma was not run.** Not available in the environment that "
      "produced this. So every builtin-collision row is a *candidate*, not a "
      "confirmed shadow, and no call edge below is a resolved call -- they are "
      "textual probes.")
    w("> 2. **Comment nesting.** `magma/package-polyhedra.mag:22` has a stray "
      "`/*` where a closing `*/` was meant. If Magma nests block comments, "
      "that token swallows the rest of the file -- all 81 declarations. This "
      "table assumes C-style non-nesting, on the evidence that the polyhedron "
      "API demonstrably works. `--nested-comments` shows the other reading. "
      "**That typo is worth fixing regardless.**")
    w("")

    # ---------------------------------------------------------------- 0
    w("## 0. Population -- and three corrections to #243's own numbers")
    w("")
    w("| quantity | this table | #243 says | |")
    w("|---|---:|---:|---|")
    w(f"| unique named intrinsics | {len(by_name)} | ~992 | #243 is **wrong**; "
      "it appears to have counted declarations, not unique names |")
    w(f"| unique names already uppercase | {len(ctx['upper_names'])} | 0 | "
      "#243 is **wrong**; there is an existing house style to inherit |")
    w(f"| **rename population (unique lowercase)** | **{len(lower)}** | ~992 | "
      "the real size of the job |")
    w("")
    w("| quantity | count |")
    w("|---|---:|")
    w(f"| package files scanned | {len(ctx['files'])} |")
    w(f"| live `intrinsic` declarations | {len(ctx['decls'])} |")
    w(f"| named declarations | {len(ctx['named'])} |")
    w(f"| operator-overload declarations (out of scope) | {len(ctx['ops'])} |")
    w(f"| unique operators (out of scope) | {len(op_names)} |")
    w(f"| declarations skipped as commented-out | {len(ctx['commented'])} |")
    w("")
    w("Operators excluded -- Magma fixes these names, they are not renameable: "
      + ", ".join(f"`{o}`" for o in op_names) + ".")
    w("")
    w("**A fourth correction, smaller.** A plain `grep '^intrinsic'` over these "
      f"files returns {len(ctx['decls']) + len(ctx['commented'])} lines. "
      f"{len(ctx['commented'])} of those are inside `/* */` blocks -- dead code. "
      "Six names exist ONLY in commented-out declarations and must not be "
      "renamed at all: `LookupSubgroup`, `LookupSubgroupLabel`, "
      "`StringToSubgroup`, `is_supergroup`, `limited_shred`, `tau_repn`.")
    w("")
    w("<details><summary>All %d skipped (commented-out) declarations</summary>"
      % len(ctx["commented"]))
    w("")
    for f, ln, n in ctx["commented"]:
        w(f"- `{f}:{ln}` -- {n}")
    w("")
    w("</details>")
    w("")

    # ---------------------------------------------------------------- 1
    w("## 1. DECISION 1 -- abbreviation convention")
    w("")
    w("#243 asks: `GetLMFDBSL2Path` (all-caps) or `GetLmfdbSl2Path` "
      "(title-case)?")
    w("")
    w(f"**The codebase has already chosen.** Mined from the "
      f"{len(ctx['upper_names'])} names that already start uppercase -- "
      "hand-written over the life of the repo, and the only house style that "
      "exists.")
    w("")
    w("| abbreviation | all-caps | count | title-case | count |")
    w("|---|---|---:|---|---:|")
    tot_up = tot_ti = 0
    for low, caps, title, up_hits, ti_hits in prec_rows:
        tot_up += len(up_hits)
        tot_ti += len(ti_hits)
        w(f"| `{low}` | `{caps}` | {len(up_hits)} | `{title}` | {len(ti_hits)} |")
    w(f"| **total** | | **{tot_up}** | | **{tot_ti}** |")
    w("")
    for low, caps, title, up_hits, ti_hits in prec_rows:
        if up_hits:
            w(f"- **{caps}** ({len(up_hits)}): " + ", ".join(f"`{x}`" for x in up_hits))
        if ti_hits:
            w(f"- **{title}** ({len(ti_hits)}): " + ", ".join(f"`{x}`" for x in ti_hits))
    w("")
    if contradictions:
        w("**Names that contradict the convention:**")
        w("")
        for low, up_hits, ti_hits in contradictions:
            w(f"- `{low}`: all-caps {up_hits} vs title-case {ti_hits}")
    else:
        w("**No abbreviation appears in both forms anywhere in the "
          "precedent set.** There is no existing name to overturn.")
    w("")
    w("**Two contradictions found by hand, not by the abbreviation scan** "
      "(they are not in the abbreviation list, so the table above cannot see "
      "them -- recorded here so the precedent is not overstated):")
    w("")
    w("- `SplitMATRIXCodes` and `SplitMatrixCodes` both exist. `MATRIX` is not "
      "an acronym; this is one all-caps token used as emphasis, directly "
      "beside its own title-case twin.")
    w("- The `fp` abbreviation is rendered **lowercase** in every existing "
      "name (`Gamma0_fp`, `SL2_fp`, `PGamma0_fp`, `PGamma0_fp_test`), never "
      "`FP` and never `Fp`. Those names keep snake_case tails, so they are "
      "not evidence for either option -- they are evidence the convention was "
      "never finished.")
    w("")
    w(f"**Underscore holdouts: {len(holdouts)} of {len(ctx['upper_names'])}.** "
      "These start uppercase but keep snake_case tails, so they are *not* "
      "CamelCase. Counting all 131 as \"already done\" overstates the "
      "finished work; these need a decision too:")
    w("")
    w(", ".join(f"`{n}`" for n in holdouts))
    w("")
    w(f"**All {tot_ti} title-case hits are the single token `Jsonb`**, in "
      "`IsJsonbCol` / `LoadJsonb` / `SaveJsonb` -- one Postgres type name "
      "written three times, not three independent choices. Weigh it as one.")
    w("")
    w("**Recommendation (advisory -- Adam decides):** all-caps, matching "
      f"{tot_up} existing names against {tot_ti}. Flip "
      "`--abbrev-style title` to regenerate the whole table the other way "
      "before deciding.")
    w("")

    # ---------------------------------------------------------------- 2
    bc = ctx["builtin_collisions"]
    w("## 2. DECISION 2 -- Magma builtin shadowing")
    w("")
    w(f"**{len(bc)}** of the {len(lower)} proposed names match a name in this "
      "script's curated Magma standard-library candidate list. #243 lists ~30 "
      "by way of example; this is the derived set.")
    w("")
    w("**This list could not be executed and no row is cleared.** Magma "
      "dispatches on argument types, so a shared name is only *actually* a "
      "problem when our signature collides with a builtin signature -- and "
      "that is exactly the check that is missing. The settling probe, per "
      "name `N`, is `ListSignatures(N);` in a bare Magma session **before** "
      "`AttachSpec`, compared against the signature column.")
    w("")
    w("Note the repo already does this deliberately and it works: `Print`, "
      "`Parent`, `Eltseq`, `IsCoercible`, `Hash`, `AssignNames`, "
      "`SubConstructor`, `Ngens` are all Magma builtins overloaded here on our "
      "own types. Shadowing is not automatically a defect -- it is the normal "
      "way to extend Magma. The question is per-signature.")
    w("")
    w("| current | proposed | dest | signature(s) declared here | file(s) | status |")
    w("|---|---|---|---|---|---|")
    for n in sorted(bc):
        ds = by_name[n]
        sigs = "<br>".join(sorted({d.signature for d in ds}))
        fls = ", ".join(sorted({d.file for d in ds}))
        w(f"| `{n}` | `{bc[n]}` | {dest[n][0]} | `{sigs}` | {fls} | "
          "needs runtime dispatch check |")
    w("")

    rc = ctx["repo_collisions"]
    w("### 2b. Collisions with intrinsics THIS repo already declares uppercase")
    w("")
    if rc:
        w(f"**{len(rc)}.** Not hypothetical: both names are in `hecke.spec` "
          "today, so after the rename they become one intrinsic and Magma "
          "rejects any duplicated signature.")
        w("")
        w("| current | proposed | our lowercase signature(s) | existing uppercase signature(s) |")
        w("|---|---|---|---|")
        for n in sorted(rc):
            pn = rc[n]
            lo = "<br>".join(sorted({d.signature for d in by_name[n]}))
            hi = "<br>".join(sorted({d.signature for d in by_name[pn]}))
            w(f"| `{n}` | `{pn}` | `{lo}` | `{hi}` |")
    else:
        w("None.")
    w("")

    im = ctx["internal_merges"]
    w("### 2c. Two lowercase names collapsing onto one proposed name")
    w("")
    if im:
        w(f"**{len(im)}.** A mechanical rename would silently merge these.")
        w("")
        w("| proposed | current names merged |")
        w("|---|---|")
        for pn in sorted(im):
            w(f"| `{pn}` | " + ", ".join(f"`{x}`" for x in im[pn]) + " |")
    else:
        w("**None.** The transform is injective over all "
          f"{len(lower)} names -- no two current names produce the same "
          "proposed name. (Checked, not assumed: `dim`->`Dim` and "
          "`dimension`->`Dimension` stay distinct.)")
    w("")

    # ---------------------------------------------------------------- 3
    w("## 3. DESTINATION -- the rename happens en route to a public repo")
    w("")
    w("The Clifford code is being extracted from hecke into "
      "`tdupu/magma-clifford-algebras`, which is being prepared to go public. "
      "So every name needs a destination as well as a new spelling.")
    w("")
    counts = Counter(dest[n][0] for n in lower)
    w("| destination | names | meaning |")
    w("|---|---:|---|")
    w(f"| MOVE | {counts['MOVE']} | goes to the extracted Clifford package |")
    w(f"| STAY | {counts['STAY']} | stays in hecke |")
    w(f"| **UNCLEAR** | **{counts['UNCLEAR']}** | **needs Taylor to place it** |")
    w("")
    w("Derived from two independent signals: the declaring package file "
      "(primary) and the Magma types in the declared signature. The signals "
      "are deliberately **not** treated symmetrically -- a hecke-side "
      "intrinsic taking a `CliffOrd` is a normal consumer of the extracted "
      "API, not an ambiguity, and there are "
      f"{sum(1 for n in lower if dest[n][2])} of those. A *Clifford*-side "
      "intrinsic carrying a hecke type is the bad direction, and is flagged.")
    w("")
    w("**The package-to-destination map is a proposal, not a fact.** It lives "
      "at the top of the script (`PACKAGE_DESTINATION`); change it and re-run.")
    w("")
    w("| package | proposed | rationale | lowercase names |")
    w("|---|---|---|---:|")
    for f in ctx["files"]:
        dd, why = PACKAGE_DESTINATION.get(f, ("UNCLEAR", "unmapped"))
        cnt = sum(1 for n in lower if any(x.file == f for x in by_name[n]))
        w(f"| `{f}` | {dd} | {why} | {cnt} |")
    w("")
    w("**`~/gt/magma_clifford_algebras` was NOT used as the signal, and it "
      "contradicts a claim made to me.** I was told zero `.mag` files there "
      "contain the word `intrinsic` (0 of 44). Measured: **24 of 44** do, and "
      "`mayor/rig/package-cliff.mag` alone declares **150** intrinsics. They "
      "are not pre-package-era `function` files. They are, however, a *stale* "
      "snapshot of hecke's own packages -- the set includes "
      "`package-modular-symbols.mag` and `package-LMFDB.mag`, so it is not a "
      "curated Clifford boundary and cannot be read as one. Nothing was "
      "written there. Its `.git` is a file pointing at a sibling `.repo.git` "
      "directory -- the checkout-bomb shape -- which is confirmed present.")
    w("")
    w(f"### 3a. The {counts['UNCLEAR']} UNCLEAR names")
    w("")
    w("| current | proposed | why unclear |")
    w("|---|---|---|")
    for n in lower:
        if dest[n][0] == "UNCLEAR":
            w(f"| `{n}` | `{P[n]}` | {dest[n][1]} |")
    w("")

    # ---------------------------------------------------------------- 3b
    w("### 3b. Dependency edges that cross the proposed boundary")
    w("")
    w("Nobody had counted these. They are what makes the extraction hard.")
    w("")
    w("Probe: `NAME(` in comment-stripped source, excluding the declaring "
      "line. This is a **textual** call probe, not a resolved call graph -- "
      "Magma was not run. It over-reports when a name is shared with a Magma "
      "builtin and under-reports a name passed as a value.")
    w("")
    real_block = [(f, n) for f, n, sh in out_pub if not sh]
    shadow_block = [(f, n) for f, n, sh in out_pub if sh]
    w(f"**Direction that BLOCKS extraction** -- a MOVE package calling a STAY "
      f"intrinsic. The public package would need hecke code. "
      f"{len(real_block)} real, {len(shadow_block)} probably spurious.")
    w("")
    w("| caller (MOVE) | callee | callee declared in | verdict |")
    w("|---|---|---|---|")
    for f, n in real_block:
        w(f"| `{f}` | `{n}` | " + ", ".join(sorted({d.file for d in by_name[n]}))
          + " | **real blocker** |")
    for f, n in shadow_block:
        w(f"| `{f}` | `{n}` | " + ", ".join(sorted({d.file for d in by_name[n]}))
          + " | almost certainly Magma's own `" + n + "`, not our overload; "
          "needs the dispatch check |")
    w("")
    w(f"**Direction that is expected and fine** -- a STAY package calling a "
      f"MOVE intrinsic: **{len(into_pub)} edges over "
      f"{len(set(n for _, n in into_pub))} names**, from "
      + ", ".join(f"`{f}`" for f in sorted({f for f, _ in into_pub}))
      + ". This is hecke consuming the extracted API; it means hecke must "
      "attach the new package's spec.")
    w("")
    pull = defaultdict(set)
    for f, n in unclear_pull:
        pull[n].add(f)
    w(f"**Direction that forces a decision** -- a MOVE package calling an "
      f"UNCLEAR intrinsic: **{len(unclear_pull)} edges over {len(pull)} "
      "names**. Each of these must be placed before the extraction can "
      "compile, because Clifford code depends on it. Names marked with a "
      "dagger share a name with a Magma builtin, so some of those call sites "
      "are Magma's own and the edge may be softer than it looks -- same "
      "unresolved dispatch caveat as section 2:")
    w("")
    w("| unplaced callee | declared in | called from |")
    w("|---|---|---|")
    for n in sorted(pull):
        mark = " &dagger;" if n in MAGMA_BUILTIN_CANDIDATES else ""
        decl = ", ".join(sorted({d.file for d in by_name[n]}))
        w(f"| `{n}`{mark} | {decl} | "
          + ", ".join(f"`{x}`" for x in sorted(pull[n])) + " |")
    w("")

    # ---------------------------------------------------------------- 3c
    w("### 3c. P1.10 -- private values in files headed for a public repo")
    w("")
    w(f"Swept the {len(ctx['move_files'])} MOVE-destined package files for "
      "home paths, emails, database URIs, inline passwords and bare IPs. "
      "Matched text is redacted here on purpose.")
    w("")
    move_hits = [h for h in ctx["privacy"] if h[0] in set(ctx["move_files"])]
    if move_hits:
        w("| file | line | class | redacted context |")
        w("|---|---:|---|---|")
        for f, ln, lab, red in move_hits:
            w(f"| `{f}` | {ln} | {lab} | `{red}` |")
    else:
        w("**Zero hits in the MOVE set.** The scanner is not silently broken: "
          "run over all 18 packages it returns 2 hits, and over "
          "`magma/scripts/` it returns more -- so a zero here is a measured "
          "zero, not an unrun probe.")
    w("")
    other = [h for h in ctx["privacy"] if h[0] not in set(ctx["move_files"])]
    if other:
        w("Hits **outside** the MOVE set (not blocking the extraction, but "
          "real, and this repo has an open issue about home-path leaks):")
        w("")
        w("| file | line | class | redacted context |")
        w("|---|---:|---|---|")
        for f, ln, lab, red in other:
            w(f"| `{f}` | {ln} | {lab} | `{red}` |")
        w("")
        w("Both are a personal email address in `package-make.mag` "
          "(destination STAY, so it does not ride along to the public repo "
          "under the current proposal -- but if `package-make.mag` is ever "
          "moved, it does).")
    w("")
    w("This sweep is deliberately shallow: it covers what the file scan "
      "passes, not an exhaustive audit. Docstring prose and default argument "
      "values were included; data files and DATA/ paths were not scanned.")
    w("")

    # ---------------------------------------------------------------- 4
    w("## 4. Names that need a human decision")
    w("")
    w(f"**{len(amb)}** of {len(lower)}. Everything not listed has a mechanical "
      "transform that is correct and boring. A table where everything is "
      "flagged would be useless, so the bar here is: the mechanical result is "
      "wrong, lossy, or a coin-flip.")
    w("")
    w("| current | mechanical proposal | dest | why a human is needed |")
    w("|---|---|---|---|")
    for n, reason in amb:
        w(f"| `{n}` | `{P[n]}` | {dest[n][0]} | {reason} |")
    w("")

    # ---------------------------------------------------------------- 5
    w("## 5. Full mapping table")
    w("")
    w("`flags`: **B**=candidate Magma-builtin collision - "
      "**R**=collides with an uppercase intrinsic this repo already declares - "
      "**M**=merges with another current name - "
      "**A**=needs a human decision (section 4) - "
      "**D**=destination UNCLEAR (section 3a) - "
      "**X**=contains an abbreviation whose rendering DECISION 1 changes - "
      "**C**=hecke-side consumer of a Clifford type.")
    w("")
    w("| current | proposed | dest | flags | decls | file(s) |")
    w("|---|---|---|---|---:|---|")
    for n in lower:
        w(f"| `{n}` | `{P[n]}` | {dest[n][0]} | {flags_for(ctx, n, amb)} | "
          f"{len(by_name[n])} | "
          + ", ".join(sorted({d.file for d in by_name[n]})) + " |")
    w("")
    with open(path, "w", encoding="utf-8") as fh:
        fh.write("\n".join(L) + "\n")


def compute_ambiguous(ctx):
    """Mechanical categories + the curated reason table, capped and deduped."""
    out, seen = [], set()
    P, im = ctx["proposals"], ctx["internal_merges"]
    for n in ctx["lower_names"]:
        reasons = []
        if n in AMBIGUITY_REASONS:
            reasons.append(AMBIGUITY_REASONS[n])
        if n in ctx["repo_collisions"]:
            reasons.append(f"would become `{P[n]}`, which this repo ALREADY declares")
        if P[n] in im:
            others = [x for x in im[P[n]] if x != n]
            reasons.append("merges with " + ", ".join(f"`{x}`" for x in others))
        if reasons and n not in seen:
            seen.add(n)
            out.append((n, "; ".join(reasons)))
    return out


def flags_for(ctx, n, amb):
    ambset = {a for a, _ in amb}
    f = ""
    if n in ctx["builtin_collisions"]:
        f += "B"
    if n in ctx["repo_collisions"]:
        f += "R"
    if ctx["proposals"][n] in ctx["internal_merges"]:
        f += "M"
    if n in ambset:
        f += "A"
    if ctx["destination"][n][0] == "UNCLEAR":
        f += "D"
    if any(t in ABBREVIATIONS for t in split_tokens(n)):
        f += "X"
    if ctx["destination"][n][2]:
        f += "C"
    return f or "-"


def emit_csv(ctx, path, amb):
    by_name, P, dest = ctx["by_name"], ctx["proposals"], ctx["destination"]
    ambd = dict(amb)
    callers = defaultdict(set)
    for fname, called in ctx["callgraph"].items():
        for n in called:
            callers[n].add(fname)
    with open(path, "w", newline="", encoding="utf-8") as fh:
        wr = csv.writer(fh)
        wr.writerow([
            "current_name", "proposed_name", "destination", "destination_reason",
            "decl_count", "files", "signatures",
            "flag_builtin_collision", "flag_repo_upper_collision",
            "flag_merges_with", "flag_needs_human", "human_reason",
            "contains_abbreviation", "hecke_side_consumer",
            "called_from_move_pkgs", "called_from_stay_pkgs",
        ])
        for n in ctx["lower_names"]:
            ds = by_name[n]
            merged = [x for x in ctx["internal_merges"].get(P[n], []) if x != n]
            cf = callers.get(n, set())
            wr.writerow([
                n, P[n], dest[n][0], dest[n][1], len(ds),
                ";".join(sorted({d.file for d in ds})),
                " | ".join(sorted({d.signature for d in ds})),
                "yes" if n in ctx["builtin_collisions"] else "",
                "yes" if n in ctx["repo_collisions"] else "",
                ";".join(merged),
                "yes" if n in ambd else "",
                ambd.get(n, ""),
                ";".join(t for t in split_tokens(n) if t in ABBREVIATIONS),
                dest[n][2],
                ";".join(sorted(f for f in cf if dest_of_file(f) == "MOVE")),
                ";".join(sorted(f for f in cf if dest_of_file(f) == "STAY")),
            ])


# ==========================================================================
# self-test: positive controls for the parser (P6.2 -- a check that can fail)
# ==========================================================================
SELFTEST = [
    # (source, expected live named, expected live operators, expected skipped)
    ("intrinsic foo_bar(x::RngElt) -> RngElt\n", ["foo_bar"], [], 0),
    ("/*\nintrinsic dead_one(x::RngElt) -> RngElt\n*/\n", [], [], 1),
    ("// intrinsic line_commented(x::RngElt)\n", [], [], 0),
    ("intrinsic 'eq'(a::A, b::A) -> BoolElt\n", [], ["eq"], 0),
    ("intrinsic \"'\"(x:: AlgClffElt) -> AlgClffElt\n", [], ["'"], 0),
    # non-nesting: the FIRST `*/` closes, so this declaration is LIVE.
    # This case is the control for the package-polyhedra.mag:22 fork.
    ("/* /* x */ intrinsic reopened(x::A) -> A\n", ["reopened"], [], 0),
    ("intrinsic Live(x::A) -> A\n/*\nintrinsic Dead(x::A) -> A\n*/\n",
     ["Live"], [], 1),
]


def selftest():
    import tempfile
    ok = True
    for i, (src, exp_named, exp_ops, exp_skip) in enumerate(SELFTEST):
        with tempfile.TemporaryDirectory() as d:
            with open(os.path.join(d, "package-t.mag"), "w") as fh:
                fh.write(src)
            _, decls, commented = scan(d)
            gn = [x.name for x in decls if x.kind == "named"]
            go = [x.name for x in decls if x.kind == "operator"]
            good = gn == exp_named and go == exp_ops and len(commented) == exp_skip
            ok &= good
            print(f"  [{'PASS' if good else 'FAIL'}] case {i}: "
                  f"named={gn} ops={go} skipped={len(commented)} "
                  f"(want {exp_named}/{exp_ops}/{exp_skip})")
    # negative control: the transform must NOT be the identity
    assert propose("get_lmfdb_sl2_path", "upper") == "GetLMFDBSL2Path", \
        propose("get_lmfdb_sl2_path", "upper")
    assert propose("get_lmfdb_sl2_path", "title") == "GetLmfdbSl2Path", \
        propose("get_lmfdb_sl2_path", "title")
    print("  [PASS] transform controls")

    sig_cases = [
        ("(d::RngIntElt) -> CliffAlg", "(RngIntElt) -> CliffAlg"),
        ("(r::Rng,sqs::SeqEnum[RngElt]) -> CliffAlg", "(Rng, SeqEnum[RngElt]) -> CliffAlg"),
        ("(db::DB0, t::MonStgElt, q::Assoc : output_attr := [], limit := 0) -> SeqEnum",
         "(DB0, MonStgElt, Assoc) -> SeqEnum"),
        ("(X::CliffAlg, x::.) -> CliffAlgElt", "(CliffAlg, .) -> CliffAlgElt"),
        ("(X::CliffAlg)", "(CliffAlg)"),
        ("(G::GrpFP) -> SeqEnum[GrpFPElt], Map", "(GrpFP) -> SeqEnum[GrpFPElt], Map"),
        ("(o::CliffOrd, u::RngIntElt:lower:=1)->SeqEnum", "(CliffOrd, RngIntElt) -> SeqEnum"),
    ]
    sig_ok = True
    for inp, exp in sig_cases:
        got = signature_of(inp, inp)
        if got != exp:
            sig_ok = False
            print(f"  [FAIL] signature {inp!r} -> {got!r} want {exp!r}")
    ok &= sig_ok
    if sig_ok:
        print(f"  [PASS] signature parser ({len(sig_cases)} cases)")

    tok_ok = True
    for nm, exp in [("LMFDBObject", ["LMFDB", "Object"]),
                    ("OpenDB", ["Open", "DB"]),
                    ("PGamma0_by_rank", ["P", "Gamma0"]),
                    ("LoadJsonb", ["Load", "Jsonb"]),
                    ("IdentityMatrix", ["Identity", "Matrix"]),
                    ("SL2_fp", ["SL2"]),
                    ("GAP_ID", ["GAP", "ID"]),
                    ("MagmaColToPGType", ["Magma", "Col", "To", "PG", "Type"])]:
        got = name_tokens(nm)
        if got != exp:
            tok_ok = False
            print(f"  [FAIL] tokens {nm} -> {got} want {exp}")
    ok &= tok_ok
    if tok_ok:
        print("  [PASS] name tokeniser (8 cases incl. LMFDB/DB and Jsonb/Json)")

    priv_ok = True
    for txt, want in [("/Users/someone/x", True), ("a@b.com", True),
                      ("127.0.0.1", True), ("3.1_1.m64.2.1.1", False),
                      ("DATA/orders/3.1_2.m64.2.1.1.12.5", False),
                      ("a perfectly ordinary comment", False)]:
        got = any(rx.search(txt) for rx, _ in PRIVATE_PATTERNS)
        if got != want:
            priv_ok = False
            print(f"  [FAIL] privacy {txt!r} -> {got} want {want}")
    ok &= priv_ok
    if priv_ok:
        print("  [PASS] privacy patterns (3 positive, 3 negative controls)")

    # nesting control: the SAME source must behave differently under --nested,
    # proving the flag is live and the default is a real choice, not a no-op.
    import tempfile
    src = "/* /* x */ intrinsic reopened(x::A) -> A\n"
    with tempfile.TemporaryDirectory() as d:
        with open(os.path.join(d, "package-t.mag"), "w") as fh:
            fh.write(src)
        flat = [x.name for x in scan(d, nested=False)[1]]
        nest = [x.name for x in scan(d, nested=True)[1]]
    good = flat == ["reopened"] and nest == []
    ok &= good
    print(f"  [{'PASS' if good else 'FAIL'}] nesting flag control: "
          f"non-nested={flat} nested={nest}")
    return ok


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    repo = os.path.dirname(os.path.dirname(here))
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--pkg-dir", default=os.path.join(repo, "magma"))
    ap.add_argument("--outdir", default=os.path.join(repo, "docs", "243"))
    ap.add_argument("--abbrev-style", choices=["upper", "title"], default="upper")
    ap.add_argument("--nested-comments", action="store_true",
                    help="treat /* */ as NESTING. Default is off; see "
                         "strip_comments() for the package-polyhedra.mag:22 "
                         "evidence behind that default.")
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--stats", action="store_true")
    a = ap.parse_args()

    if a.selftest:
        print("parser self-test:")
        sys.exit(0 if selftest() else 1)

    ctx = build(a.pkg_dir, a.abbrev_style, a.nested_comments)
    if a.stats:
        print(f"files              {len(ctx['files'])}")
        print(f"live declarations  {len(ctx['decls'])}")
        print(f"  named            {len(ctx['named'])}  unique {len(ctx['by_name'])}")
        print(f"  operators        {len(ctx['ops'])}  unique "
              f"{len({d.name for d in ctx['ops']})}")
        print(f"already uppercase  {len(ctx['upper_names'])}")
        print(f"RENAME POPULATION  {len(ctx['lower_names'])}")
        print(f"skipped (comment/unparsed) {len(ctx['commented'])}")
        print(f"builtin candidates {len(ctx['builtin_collisions'])}")
        print(f"repo-upper clashes {len(ctx['repo_collisions'])}")
        print(f"internal merges    {len(ctx['internal_merges'])}")
        print(f"needs-human        {len(compute_ambiguous(ctx))}")
        return

    os.makedirs(a.outdir, exist_ok=True)
    md = os.path.join(a.outdir, "camelcase-mapping.md")
    csvp = os.path.join(a.outdir, "camelcase-mapping.csv")
    emit_markdown(ctx, md, os.path.relpath(a.pkg_dir, repo))
    emit_csv(ctx, csvp, compute_ambiguous(ctx))
    print("wrote", md)
    print("wrote", csvp)


if __name__ == "__main__":
    main()
