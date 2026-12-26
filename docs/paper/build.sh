#!/bin/sh
# Build curo.tex and report the page count.
#
#   ./build.sh            # tectonic if present, else pdflatex x2
#   ./build.sh --bibtex   # pdflatex, bibtex, pdflatex, pdflatex
#
# --bibtex needs \usebibtextrue in curo.tex, the ieeetran package, and a real
# TeX Live install (tectonic resolves the inline bibliography on its own).

set -e
cd "$(dirname "$0")"

pagecount() {
    # xdvipdfmx and pdftex both state this in the log; fall back to Spotlight.
    pages=$(grep -oE 'Output written on curo\.(xdv|pdf) \([0-9]+ page' curo.log 2>/dev/null \
            | grep -oE '[0-9]+' | head -1)
    [ -z "$pages" ] && pages=$(mdls -raw -name kMDItemNumberOfPages curo.pdf 2>/dev/null)
    echo "$pages"
}

report() {
    echo
    echo "=== warnings worth reading ==="
    grep -E 'Overfull|LaTeX Warning|undefined (reference|citation)' curo.log \
        | sort -u | head -30 || echo "(none)"
    echo
    OF=$(grep -c 'Overfull' curo.log 2>/dev/null || true); OF=${OF:-0}
    UD=$(grep -ciE 'reference.*undefined|citation.*undefined' curo.log 2>/dev/null || true); UD=${UD:-0}
    echo "Overfull boxes:       $OF"
    echo "Undefined refs/cites: $UD"
    echo
    P=$(pagecount)
    echo "=== PAGE COUNT: ${P:-unknown} ==="
    if [ -n "$P" ] && [ "$P" -gt 10 ] 2>/dev/null; then
        echo "Over the strict 10-page budget by $((P - 10))."
        echo "See VERIFICATION.md section 1 for the ranked cuts and their measured savings."
    fi
}

# --- figures: rebuild any whose source is newer than its PDF ---------------
if command -v tectonic >/dev/null 2>&1; then
    for f in fig/*.tex; do
        [ -e "$f" ] || continue
        pdf="${f%.tex}.pdf"
        if [ ! -e "$pdf" ] || [ "$f" -nt "$pdf" ]; then
            echo "--- figure: $f"
            ( cd fig && tectonic -X compile "$(basename "$f")" >/dev/null 2>&1 ) \
                || { echo "figure $f failed to build" >&2; exit 1; }
        fi
    done
fi

# --- tectonic: self-contained, no sudo, fetches only what the document needs --
if command -v tectonic >/dev/null 2>&1 && [ "$1" != "--bibtex" ]; then
    echo "--- tectonic -X compile curo.tex"
    tectonic -X compile curo.tex --keep-logs >/dev/null 2>&1 \
        || { tectonic -X compile curo.tex --keep-logs 2>&1 | tail -40; exit 1; }
    report
    exit 0
fi

# --- pdflatex path -----------------------------------------------------------
for d in /Library/TeX/texbin /usr/local/texlive/*/bin/* /opt/homebrew/bin; do
    [ -x "$d/pdflatex" ] && PATH="$d:$PATH" && export PATH && break
done

if ! command -v pdflatex >/dev/null 2>&1; then
    cat >&2 <<'EOF'
No TeX engine found. Lightest option, no admin password needed:

    brew install tectonic        # ~130 MB with deps, self-contained

Full TeX Live if you want pdflatex and bibtex:

    brew install --cask basictex # ~100 MB, needs your admin password
    eval "$(/usr/libexec/path_helper)"
    sudo tlmgr install ieeetran cite

Then re-run this script.
EOF
    exit 1
fi

if ! kpsewhich IEEEtran.cls >/dev/null 2>&1; then
    echo "IEEEtran.cls not found. Install it:  sudo tlmgr install ieeetran" >&2
    exit 1
fi

run() { echo "--- $*"; "$@" >/dev/null 2>&1 || { "$@" | tail -40; exit 1; }; }

run pdflatex -interaction=nonstopmode -halt-on-error curo
if [ "$1" = "--bibtex" ]; then
    run bibtex curo
    run pdflatex -interaction=nonstopmode -halt-on-error curo
fi
run pdflatex -interaction=nonstopmode -halt-on-error curo

report
