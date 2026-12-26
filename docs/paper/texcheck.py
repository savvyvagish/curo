#!/usr/bin/env python3
"""Structural checks on a LaTeX source, for use when no compiler is available.

Catches the error classes that actually break hand-written IEEE papers:
column-count mismatches in tabulars, unbalanced braces/environments,
unescaped specials, and dangling \\ref/\\cite.
"""
import re
import sys
from pathlib import Path

src = Path(sys.argv[1]).read_text()
lines = src.split("\n")
problems = []


def report(kind, lineno, msg):
    problems.append((kind, lineno, msg))


# --- strip comments for structural analysis (keep line numbering) -------------
stripped = []
for raw in lines:
    out, i, n = "", 0, len(raw)
    while i < n:
        if raw[i] == "\\" and i + 1 < n:
            out += raw[i : i + 2]
            i += 2
            continue
        if raw[i] == "%":
            break
        out += raw[i]
        i += 1
    stripped.append(out)
body = "\n".join(stripped)

# --- 1. brace balance --------------------------------------------------------
depth = 0
for ln, text in enumerate(stripped, 1):
    i, n = 0, len(text)
    while i < n:
        if text[i] == "\\" and i + 1 < n:
            i += 2
            continue
        if text[i] == "{":
            depth += 1
        elif text[i] == "}":
            depth -= 1
            if depth < 0:
                report("BRACE", ln, "closing brace with no opener")
                depth = 0
        i += 1
if depth != 0:
    report("BRACE", len(lines), f"document ends with brace depth {depth}")

# --- 2. environment nesting --------------------------------------------------
env_stack = []
for ln, text in enumerate(stripped, 1):
    for m in re.finditer(r"\\(begin|end)\{([^}]+)\}", text):
        kind, name = m.group(1), m.group(2)
        if kind == "begin":
            env_stack.append((name, ln))
        else:
            if not env_stack:
                report("ENV", ln, rf"\end{{{name}}} with nothing open")
            elif env_stack[-1][0] != name:
                open_name, open_ln = env_stack[-1]
                report("ENV", ln, rf"\end{{{name}}} closes \begin{{{open_name}}} from line {open_ln}")
                env_stack.pop()
            else:
                env_stack.pop()
for name, ln in env_stack:
    report("ENV", ln, rf"\begin{{{name}}} never closed")

# --- 3. math mode parity -----------------------------------------------------
dollars = 0
for ln, text in enumerate(stripped, 1):
    i, n = 0, len(text)
    while i < n:
        if text[i] == "\\" and i + 1 < n:
            i += 2
            continue
        if text[i] == "$":
            dollars += 1
        i += 1
if dollars % 2:
    report("MATH", 0, f"odd number of unescaped $ ({dollars}) — unbalanced math mode")

# --- 4. tabular column counts ------------------------------------------------
def count_cols(spec):
    """Columns declared by a tabular preamble."""
    spec = re.sub(r"@\{[^}]*\}", "", spec)       # drop @{...}
    spec = re.sub(r"p\{[^}]*\}", "P", spec)      # p{..} -> one column
    spec = re.sub(r"[mb]\{[^}]*\}", "P", spec)
    spec = re.sub(r">\{[^}]*\}", "", spec)
    spec = re.sub(r"<\{[^}]*\}", "", spec)
    return sum(1 for ch in spec if ch in "lcrP")


i = 0
while i < len(stripped):
    m = re.search(r"\\begin\{tabular\}\s*(\[[^\]]*\])?\s*\{", stripped[i])
    if not m:
        i += 1
        continue
    start_ln = i + 1
    # gather the preamble, which may wrap lines
    chunk = stripped[i][m.end() - 1 :]
    j = i
    while chunk.count("{") > chunk.count("}"):
        j += 1
        chunk += "\n" + stripped[j]
    pre = chunk[1 : chunk.rfind("}") if chunk.count("}") else len(chunk)]
    # take only up to the matching close brace
    d, end = 0, None
    for k, ch in enumerate(chunk):
        if ch == "{":
            d += 1
        elif ch == "}":
            d -= 1
            if d == 0:
                end = k
                break
    spec = chunk[1:end] if end else pre
    ncols = count_cols(spec)

    # collect rows until \end{tabular}
    k = j
    buf = []
    while k < len(stripped) and "\\end{tabular}" not in stripped[k]:
        buf.append((k + 1, stripped[k]))
        k += 1
    end_ln = k + 1
    # rejoin, then split on row terminators
    joined = "\n".join(t for _, t in buf)
    joined = joined[joined.find("}", joined.find("{")) + 1 :] if end else joined
    rows = re.split(r"\\\\", joined)
    for r in rows:
        clean = r
        clean = re.sub(r"\\hline|\\cline\{[^}]*\}|\\noalign\{[^}]*\}", "", clean)
        if not clean.strip():
            continue
        # & inside braces (e.g. in \text{a & b}) is not an alignment tab; also
        # \& is escaped. Count only top-level unescaped &.
        amps, d2, p = 0, 0, 0
        while p < len(clean):
            if clean[p] == "\\" and p + 1 < len(clean):
                p += 2
                continue
            if clean[p] == "{":
                d2 += 1
            elif clean[p] == "}":
                d2 -= 1
            elif clean[p] == "&" and d2 == 0:
                amps += 1
            p += 1
        cells = amps + 1
        # \multicolumn{n} swallows n columns but contributes one cell
        for mc in re.finditer(r"\\multicolumn\{(\d+)\}", clean):
            cells += int(mc.group(1)) - 1
        if cells != ncols:
            snippet = " ".join(clean.split())[:60]
            report(
                "TABULAR",
                start_ln,
                f"row has {cells} cells, preamble declares {ncols} "
                f"(spec '{spec.strip()}'): {snippet}",
            )
    i = end_ln

# --- 5. labels and refs ------------------------------------------------------
labels = set(re.findall(r"\\label\{([^}]+)\}", body))
refs = set(re.findall(r"\\(?:page)?ref\{([^}]+)\}", body))
for r in sorted(refs - labels):
    report("REF", 0, rf"\ref{{{r}}} has no \label")
for l in sorted(labels - refs):
    report("REF-INFO", 0, f"label '{l}' defined but never referenced")

# --- 6. cites and bibitems ---------------------------------------------------
cites = set()
for m in re.finditer(r"\\cite\{([^}]+)\}", body):
    cites.update(k.strip() for k in m.group(1).split(","))
bibs = set(re.findall(r"\\bibitem\{([^}]+)\}", body))
for c in sorted(cites - bibs):
    report("CITE", 0, f"\\cite{{{c}}} has no \\bibitem")
for b in sorted(bibs - cites):
    report("CITE", 0, f"\\bibitem{{{b}}} is never cited")

# --- 7. unescaped specials in prose -----------------------------------------
protected = re.compile(r"\\(?:texttt|url|verb|path)\{[^}]*\}")
for ln, text in enumerate(stripped, 1):
    t = protected.sub("", text)
    t = re.sub(r"\\[A-Za-z@]+", "", t)  # drop command names
    for ch, name in (("_", "underscore"), ("#", "hash")):
        p = 0
        while p < len(t):
            if t[p] == "\\" and p + 1 < len(t):
                p += 2
                continue
            if t[p] == ch:
                report("SPECIAL", ln, f"unescaped {name}: {' '.join(t.split())[:60]}")
                break
            p += 1

# --- report ------------------------------------------------------------------
order = {"BRACE": 0, "ENV": 1, "MATH": 2, "TABULAR": 3, "SPECIAL": 4, "REF": 5, "CITE": 6, "REF-INFO": 7}
problems.sort(key=lambda p: (order.get(p[0], 9), p[1]))
fatal = [p for p in problems if p[0] not in ("REF-INFO",)]
for kind, ln, msg in problems:
    where = f"line {ln}" if ln else "document"
    print(f"[{kind}] {where}: {msg}")
print()
print(f"{len(fatal)} issue(s) that could affect compilation; "
      f"{len(problems) - len(fatal)} informational.")
