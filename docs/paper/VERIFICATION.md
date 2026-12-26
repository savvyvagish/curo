# Verification checklist — `curo.tex`

Written for: you, before submitting. Everything in the paper traces to a file in
this repository; this document says which, and flags everything that does not.

---

## 1. Build status: compiles clean, 11 pages

Built with **tectonic** (`brew install tectonic`) — a self-contained TeX engine,
5 direct dependencies, no `sudo`, no conflicts, ~130 MB. It downloads only the
packages this document needs. `pdflatex`/MacTeX are still absent; tectonic was
chosen over `brew install texlive` (~5 GB, 76 deps) because the disk is near
full and nothing here needs a full distribution.

Result: **11 pages**, letter, **zero Overfull boxes, zero undefined references
or citations.**

That is **1 over the strict 10-page budget.** Before cutting text, see
§4 — the three remaining figures are still placeholder boxes reserving a fixed
0.30 column-width each, and real artwork will move the count in either
direction. Settle the figures first.

### To build it

```sh
cd docs/paper && ./build.sh            # figures if stale, then the paper
cd docs/paper && ./build.sh --bibtex   # pdflatex, bibtex, pdflatex, pdflatex
```

`build.sh` rebuilds any `fig/*.tex` whose PDF is out of date, prefers tectonic,
falls back to pdflatex, prints the warnings worth reading, and reports the page
count. The `--bibtex` path needs a real TeX Live install.

### `--bibtex` requires one edit

The bibliography defaults to an inline `thebibliography` block, so a `bibtex`
pass is a harmless no-op. To make it meaningful, set `\usebibtextrue` near the
top of `curo.tex` (line ~29); the conditional then reads `curo.bib` through
`IEEEtran.bst` instead. That path needs the `ieeetran` package installed.

### What *is* verified, without a compiler

A structural checker was run over the source. It confirms:

- brace balance across the whole document;
- `\begin`/`\end` environment matching and nesting order;
- `$` math-mode parity;
- **every `tabular` row's cell count matches its preamble's column count**,
  accounting for `\multicolumn` spans — this is the error class that most often
  breaks hand-written IEEE tables, and all 7 tabulars pass;
- every `\ref` resolves to a `\label` and every `\label` is referenced
  (two unreferenced figures were found and fixed);
- every `\cite` key resolves to a `\bibitem` and no `\bibitem` is uncited;
- no unescaped `_` or `#` outside `\texttt`/`\url` (the only `#` hits are
  `\newcommand` parameters, which are correct).

This cannot catch: package incompatibilities, float-placement failures,
overfull boxes, or anything about visual appearance.

### Page count estimate

Measured by character volume against IEEEtran conference metrics (3.5 in
column, ~58 chars/line at 10pt, ~110 lines/page; captions and bibliography at
8pt counted denser):

| Component | Lines |
|---|---:|
| Body prose | 820 |
| Bibliography (29 items) | 89 |
| Tables (6) | 105 |
| Figures (4) | 44 |
| Captions | 26 |
| Abstract | 27 |
| Title/author block | 14 |
| **Total** | **1,125** |

**Point estimate 10.2 pages; range 9.4–11.0** at ±8% for float packing and
hyphenation. So it is probably 0–1 page over your strict-10 budget, and the
uncertainty is larger than the overrun — which is why I stopped trimming
rather than cutting further on a guess.

Ranked cuts if the real compile comes in over, with measured savings:

| Cut | Saves | Cost |
|---|---:|---|
| Drop Fig. 3 (`turn-decision`) — delete the `figure` block and its one-sentence reference in §IV-E | ~16 lines (0.15 p) | Most redundant with prose; was always first on this list |
| Drop §VI-F sensitivity analysis | ~18 lines (0.16 p) | **Don't.** It is the most intellectually honest part of the evaluation |
| Merge Fig. 4's bar chart into Table IV as a final column | ~14 lines (0.13 p) | Loses the visual before/after contrast |
| Cut the §III-F `URLCache` anecdote | ~11 lines (0.10 p) | Tangential to the thesis, but it is the paper's best concrete finding |

Already applied in this pass: the Accessibility traversal-bounds table folded
into prose (§III-D), abstract cut from 281 to ~230 words, and tightening in
§I-C, §III-F, §VI-A, §VII and §VIII.

## 2. Claims you should verify before submitting

| Claim in paper | Where it came from | What to check |
|---|---|---|
| "415 tests (460 runs), zero failures or skips" | `docs/performance-report.md`; I independently counted 415 `@Test` attributes across `CuroTests/` | Re-run the suite. The count will drift the moment you add a test. |
| Test distribution table (Table III) | My own `grep -c '@Test'` per file, grouped by me into eight concerns | The grouping is my editorial judgement, not a label in the code. Check you agree with which file belongs to which concern. |
| Traversal bounds, now prose in §III-D | `AccessibilityProvider.read` | Values are literals in that function: 160, 200, 12, 40, 0.20s, 0.05s, 200 chars, 12 actions. Confirm none changed. |
| "at least 21 cells" change threshold | `VisualChangeDetector.changed`: `> 0.008` of 64×40 = 20.48 | Arithmetic is mine. Verify you agree 20.48 → "at least 21". |
| Luminance formula "green-weighted, not perceptual luma" | `(B + 2G + R)/4` on BGRA bytes in `FrameSink` | This is my characterisation. It is accurate but it is a judgement a reviewer might ask you to defend. |
| Nine fast-path conditions (Table II) | `GuidancePlanCache.install` + `.resolve` + the `analyzeOnce` guard + `waitUntilStable` shortcut | **Check this table carefully.** I partitioned one long Swift conjunction into nine rows; the partition is mine, and conditions 1–2 live in `PerceptionEngine`, not `GuidancePlanCache`. |
| "two orders of magnitude below model latency" | 52 ms local vs 2.4–11.5 s API | Holds for the API samples. Against the 21–64 s live-trial latencies it is three orders. I used the conservative figure. |
| Δ ≈ 374 ms added first-turn latency | 3088 − 2714 from `performance-measurements.json` | Single-sample subtraction. It is not a mean. |
| "roughly four times the upper end of the 2.5–5.5 s range" | 21.39 s live vs the range stated in a doc comment in `OpenAIClient.makeURLRequest` | The 2.5–5.5 s range is itself an undocumented claim in a comment with no measurement behind it in the repo. The paper says "calibrated against", which is accurate, but you may want to soften or source it. |
| macOS 27.0 deployment target, Swift 6, `MainActor` default isolation | `project.pbxproj` | Confirmed by grep. |

## 3. Experimental data still needed

Ranked by how much a reviewer will care.

1. **A task-success rate.** The paper states outright that none exists. This is
   the single thing most likely to get it rejected at an ICSE-adjacent venue.
   Minimum viable: 15–20 goals across 4–5 applications, each run to completion
   or failure, reporting completed / blocked / wrong-target / timeout counts.
   You do not need participants for this — you can be the operator, as long as
   you say so.
2. **Graded verdicts on the existing 10-task benchmark.** The harness is built
   (`Curo/Debug/BenchmarkTask.swift`), the expected answers are recorded before
   any provider runs, and the verdict picker exists. Nothing has been graded.
   Two of the ten are hallucination traps, which makes refusal rate reportable
   — that is a genuinely interesting number and it costs you one afternoon.
3. **The distribution of usable continuations (`k`).** §VI-F shows the fast
   path's value is entirely a function of this, and the only observation is a
   single request that returned 1 of 3. Log `continuations.count` and the
   fast-path hit/miss outcome for 30–50 real turns.
4. **More than one live trial.** One failed run is honest but it is also
   anecdote. Three to five runs across applications with *good* AX (Finder,
   System Settings, Safari) versus *poor* AX (Spotify, Electron apps) would
   turn §VII-A from a hypothesis into a finding.
5. **Live AX read latency on real applications.** You have 22.82 ms mean /
   115.49 ms p95 from 15 reads in one trial. Per-application figures would
   support the main-actor blocking limitation.
6. **Machine specification.** Marked `[VERIFY]` in §VI-A — the docs say
   "this MacBook Air" with no chip or RAM.

## 4. Figures you need to create

All five are placeholders. The `\curofig` macro renders a labelled box naming
the expected path until the file exists, so the document compiles now.

The captions in `curo.tex` are publication-ready and do **not** describe what to
draw. The drawing specs are here instead.

### `fig/architecture.pdf` — Fig. 1 — **done**

Drawn in TikZ as `fig/architecture.tex`, compiled to PDF, and picked up
automatically by `\curofig`. Grayscale-safe: line style and grey value carry
every distinction, so nothing is lost if the proceedings print black and white.

Two things to check before submission:

- The legend lives in the **caption**, not the figure — that is what kept the
  figure narrow enough to stay legible. If you reword the caption, keep the
  sentence defining **G**.
- It is drawn at a native 3.12in so `width=\linewidth` scales it *up* by 1.12
  into the column, putting 7pt type at ~7.8pt. If you edit it, re-check the
  native width; letting it grow past 3.5in shrinks the type instead.

A presentation version exists at `fig/architecture-slide.tex` → `.pdf`,
13.33×7.5in 16:9, laid out left-to-right with one accent colour. It is not used
by the paper.

### `fig/loop-states.pdf` — Fig. 2 (easy)

Five states: `idle`, `analysing(isFirst:)`, `guiding`, `settling`, plus the
three terminal states `completed` / `blocked` / `failed`. Edges:

- `idle → analysing(true)` on goal submission
- `analysing → guiding` on an actionable analysis with a placeable target
- `guiding → settling` on an observed action or UI event
- `settling → analysing(false)` once a transition is established
- `analysing → {completed, blocked, failed}` — **and from nowhere else**
- `suspend → idle` retaining the session; `cancel → idle` discarding it

Emphasise visually that no edge into `completed` originates at `guiding` or
`settling`.

### `fig/turn-decision.pdf` — Fig. 3 (easy)

Three-way branch after stabilisation: local continuation (≈52 ms, no network) →
text-only semantic plan (2.4–11.5 s observed) → vision fallback (21–64 s
observed in the live trial). Annotate each branch with its cost. This is the
most redundant with prose — **cut this one first if the page budget overruns.**

### `fig/overlay.png` — a screenshot you do not yet have

A real capture of the overlay: guidance bubble, flown pointer, target
highlight, on an actual screen. **There is no such screenshot anywhere in the
repository.** A systems paper about a visual guidance overlay that never shows
the overlay will be remarked on in review. Use a neutral target such as System
Settings so you are not publishing your own desktop, and check the bubble text
is legible at IEEE single-column width (≈3.5 in) before committing to it.

It is not currently referenced in `curo.tex`. Adding it means a
`\begin{figure}` near §III and one sentence of text — most naturally in
§III-A, or as the paper's teaser figure on page 1.

### Fig. 4 — already done

The per-turn bar chart is drawn in pure LaTeX `\rule` commands from the real
`performance-measurements.json` values. No asset needed, nothing to create.
Bars share a linear scale: 150 pt = 1403.9 ms.

### Placement

All floats use `[!t]` (column top), which is IEEE house style. The intended
reading order, and what each float must not drift past:

| Float | Anchored in | Must appear by |
|---|---|---|
| Fig. 1 architecture | §III opening | §III-B, or the layer names arrive before the picture |
| Table I coordinate spaces | §III-B | §III-B — the prose reads off it |
| Fig. 2 loop states | §IV opening | §IV-B |
| Table II fast-path conditions | §IV-E | §IV-E — nine rows, do not let it float to §V |
| Fig. 3 turn decision | §IV-E | §V |
| Table IV before/after | §VI-B | §VI-B |
| Fig. 4 per-turn bars | §VI-B, immediately after Table IV | same page as Table IV if possible |
| Table V API samples | §VI-D | §VI-E |
| Table VI live trial | §VI-G | §VI-G — the narrative reads off it line by line |
| Table III test distribution | §V-A | §VI |

Two are worth watching when you first compile. Table II is tall and
two-column-wide pressure may push it a page late, which breaks §IV-E badly —
if that happens, convert it to a `table*` at the top of the following page and
reference it earlier. Fig. 4 only means anything beside Table IV; if LaTeX
separates them, force them into one `figure*`/`table*` pair or merge the bars
into Table IV as a final column.

## 5. Missing project details

- **Affiliation and department** — placeholders in the author block.
- **Repository URL**, or an explicit statement that it is private — §Availability.
- **Whether `gpt-5.6-luna` / `gemini-3.7-flash` are the identifiers you want in
  print.** The paper deliberately avoids naming them in prose and refers to
  "the configured model" throughout, so you can change provider without
  touching the text. Table V's caption says "the configured provider". If you
  want the model named, it goes in §VI-A.
- **No `IEEEkeywords` / Index Terms block.** IEEE templates normally carry one;
  I left it out per your standing preference against separate keyword lines.
  Say the word and I will add it — reviewers at some venues do expect it.
- **License / artefact availability statement**, if the venue has an artefact
  track. The repo has no LICENSE file.

## 6. Citations to check

Every one of the 29 references was written from memory. **Assume author lists
and venues are approximately right and bibliographically imperfect.** Check
each against DBLP or the ACM/IEEE record; `curo.bib` is provided to make that
mechanical. The ones I am least certain about:

- `memon2013guitar` — journal volume/number/pages and the year. The paper is
  real; I am unsure whether it is 2013 or 2014 and whether the volume is 21.
- `carroll1987paradox` — page range in *Interfacing Thought*.
- `card1991information` — page range.
- `cheng2024seeclick`, `hong2024cogagent` — author lists are long and I have
  likely dropped or reordered names.
- `anthropic2024cu` — check the URL still resolves and the title is right.
- The three OpenAI documentation URLs use the `developers.openai.com` paths
  recorded in `docs/` — confirm they still resolve, as that domain has moved
  before.

Also: IEEE style wants a consistent date-accessed note on web references. None
of the five web entries has one.

## 7. Assumptions I made, marked for you

| Assumption | Why | If wrong |
|---|---|---|
| OpenAI is the production provider; Gemini is a compiled comparative adapter | `AppDelegate` line 45 passes `.openAI`; benchmark holds both | Rewrite §III-F's last paragraph |
| The live trial application can be described as "a real desktop media application" rather than named | The repo names Spotify; naming a third party in a failure report invites a different kind of scrutiny | Name it if you prefer — `docs/spotify-live-test.md` has the detail |
| "415 tests" is current | Matches both the docs and my count | Re-run and update |
| The eight-row test grouping in Table III | Mine, from filenames | Regroup as you see fit |
| First-turn latency is unchanged by the optimisation "as it must be" | 829 → 802 ms, within noise for n=1 | It is one sample each; do not claim a 27 ms improvement |
| The `unverified`-handling asymmetry between semantic and vision paths is a real difference, not a bug | `analyzeOnce` checks the wire string; `decodeAnalysis` maps unknown → nil, then `canContinue` rejects it | If you consider it a bug, §IV-C should say so instead of describing it neutrally |

## 8. Two code findings worth acting on, independent of the paper

Both surfaced while reading, neither is a paper claim.

1. **Stale doc comment, `Curo/AI/ScreenAnalysis.swift`.** The comment on
   `previousOutcome` says "Reported for diagnostics only. Nothing branches on
   it." That is no longer true: `ActionVerifier.canContinue` gates the turn on
   it, and `PerceptionEngine.analyzeOnce` rejects `as_expected` when the local
   predicate says otherwise. The paper reports this in §VI-D as documentation
   drift. In a system whose safety argument is "refuse to advance without
   evidence", a comment claiming the evidence field is inert is how a future
   reader talks themselves into deleting the check.

2. **`AIProviderStore.init` defaults to `.gemini`.** The composition root
   passes `.openAI` explicitly, so production is correct — but any new call
   site that omits the argument silently selects the non-production provider.
   A default of `.openAI`, or no default at all, removes the footgun.
