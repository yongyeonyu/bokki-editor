# Linear-style analytics dashboard

A single-file dark product-analytics dashboard in Linear's visual language — top bar, 216px sidebar, four KPI cards, a two-series activity chart, a feature-adoption panel, a nine-row accounts table and a retention cohort grid.

## Open it

Double-click `index.html`. No build, no server, no network, no install. The CSS, the SVG charts and every icon are inside that one file.

## Design target

1440×900. Measured to hold 1280 / 1366 / 1440 / 1600 / 1920 with no horizontal scroll. Below 1360px the cohort panel stacks under the table and the page grows to ~1238px, so it scrolls vertically; nothing ever reflows sideways.

## Files

| File | What it is |
|---|---|
| `index.html` | The dashboard. 57,190 B, 1,474 lines. One `<style>` block, one inline `<script>`, zero external references. |
| `linear-dashboard.pdf` | The same page as a single 15 × 9.375 in page (= 1440 × 900 px), backgrounds kept, vector text. |
| `DESIGN-SPEC.md` | The token authority: 61 tokens, every contrast ratio computed, component and a11y rules. Read it before changing colour or spacing. |
| `README.md` | This file. |

## What to change first

Three edits rebrand the whole page; everything else follows from them.

1. **`index.html:20`** — the `:root` token block, through 82. `--accent` alone re-tints the active nav bar, the Share button and chart series 1. Change tokens here, not literals further down.
2. **`index.html:960`** — the sidebar nav list, `<div class="nav">`: six `<a class="nav-item">` at 961, 971, 978, 986, 997 and 1004, plus Settings at 1016. The active item carries `aria-current="page"` and the 2px accent bar. The sidebar workspace name is at 953; the top-bar workspace and project labels at 890 and 892.
3. **`index.html:1206`** — the accounts table body: nine `<tr>`, six columns. The cohort grid is the second `<tbody>` at 1305, and its blank cells are computed by the rule in `DESIGN-SPEC.md` §9, not decoration.

Keep the three-fill accent budget and the zero-shadow rule, or it stops reading as Linear.

## Verified

Line numbers above are against `index.html` at sha256 `23365555…`. Rendered in headless Chrome 156 with the network disabled and DNS blocked: one request (the file itself), zero failed requests, zero console errors, page measured 1440×900 with no overflow, and the chart tooltip and legend toggle both work offline.
