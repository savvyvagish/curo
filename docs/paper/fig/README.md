# Figure assets for curo.tex

| File | Figure | Status |
|---|---|---|
| `architecture.tex` → `.pdf` | Fig. 1 | **done** — TikZ, grayscale-safe, native 3.12in so it scales *up* into the IEEE column |
| `architecture-slide.tex` → `.pdf` | — | **done** — 13.33×7.5in 16:9 presentation version |
| `loop-states.pdf` | Fig. 2 | not made |
| `turn-decision.pdf` | Fig. 3 | not made (and a candidate for deletion — see VERIFICATION.md §1) |
| `overlay.png` | — | not made; needs a real screenshot of the running app |

Fig. 4 (the per-turn bar chart) is drawn in LaTeX inside `curo.tex`. No asset.

Build a figure on its own:

    tectonic -X compile architecture.tex

`../build.sh` rebuilds any figure whose `.tex` is newer than its `.pdf`, then
builds the paper.

Until a file exists, `\curofig` in `curo.tex` renders a labelled box naming the
missing path, so the document always compiles.

## Design notes

Both architecture figures are grayscale-safe in structure: line style and grey
value carry every distinction. The slide version adds one accent colour, macOS
system blue, following `CuroTheme.Colors.accent` (`.controlAccentColor`). The
accent is reserved for the two places where control is constrained — the pause
gates and the barred return path — so colour carries meaning rather than
decorating.

The paper figure is drawn narrow (3.12in) on purpose. `\includegraphics
[width=\linewidth]` then scales it *up* by 1.12 into the 3.5in column, so 7pt
type prints at ~7.8pt instead of being shrunk below legibility.
