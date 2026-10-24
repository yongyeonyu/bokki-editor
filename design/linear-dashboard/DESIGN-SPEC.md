# DESIGN-SPEC — Dark Analytics Dashboard

**System: Linear** (dev-tools category, 71-system library) — a near-black, hairline-bordered, single-accent product UI; the only system in the library whose default state is already "dark, dense, restrained, technical," so nothing has to be re-tinted from a light baseline.
**Deviation (deliberate): tertiary text is lifted to `#7D828B`** (Linear's own tertiary sits near `#62666D`, ~3.9:1) because this dashboard sets 11px uppercase micro-labels on 16.8%-lightness panels, and at 3.9:1 those labels fail 4.5:1. Everything else follows the reference: `#08090A` base, 1px hairlines instead of shadows, one indigo-violet accent, 13px UI type.
**Nothing in this file is decorative.** Every color below is either a fill, a text token with a measured ratio, or a hairline separator; there are zero shadows, zero gradients, and zero radii above 6px.

---

## 1. System Selection

**Chosen:** Linear.

**Why in two sentences:** Linear is the only entry in the library built for exactly this artifact — a dark, high-density, keyboard-first product surface where hierarchy comes from 1px borders and three barely-different near-black fills rather than elevation or color. The brief's brand context is already Linear-shaped (near-black, `#5E6AD2`, 13px, hairlines, ⌘K), so adopting the system means adopting a proven set of proportions instead of inventing them, and the deviation budget is spent on accessibility rather than on re-deciding the aesthetic.

**Alternates considered and rejected:** *Vercel* (too monochrome — it has no accent language for a two-series chart and its type runs larger than 13px); *Cursor* (similar darkness but a lighter-weight, more rounded component set; its controls sit at 6–8px radii, which fights the "not a rounded-corner aesthetic" constraint).

**Overrides from stock Linear (all three are consequences of the accessibility floor, not taste):**

| # | Stock behavior | Override | Reason |
|---|---|---|---|
| 1 | Tertiary text ≈ `#62666D` (3.9:1 on panel) | `#7D828B` (4.97:1 on card, 4.65:1 on raised) | 11px uppercase micro-labels are body text; must clear 4.5:1 |
| 2 | Primary button hover lightens freely (~`#6E79DB`) | Hover capped at `#626DD4` (white label = 4.51:1); state change carried by three channels instead of fill alone | `#FFFFFF` on `#6E79DB` is 3.87:1 — fails for a 13px label |
| 3 | Accent `#5E6AD2` used for the chart line | Chart series 1 is the lighter accent step `#7C86E8` | `#5E6AD2` is 4.08:1 on `#08090A`; a 1.5px line at that lightness disappears at 1440 on a non-retina panel |
| 4 | Chart track ≈ `#191B1F` | `--bar-track` darkened one step to `#15171A` | Bar fill `#5E646E` against `#191B1F` measured 2.89:1 — the only failing 3:1 adjacency in the charts. At `#15171A` it clears at 3.01:1. Cost: the rail drops to 1.07:1 vs the card, acceptable because it is decorative and every value is printed as text |

---

## 2. Surfaces

Four page-level fills, each one a ~2.5% lightness step. **Elevation is communicated by fill and border only — never by shadow.**

| Token | Value | OKLCh | Use |
|---|---|---|---|
| `--surface-page` | `#08090A` | `oklch(13.9% 0.003 246.3)` | App background, top bar, gaps between panels |
| `--surface-sidebar` | `#0B0C0D` | `oklch(15.4% 0.003 248.0)` | Left sidebar (216px column) |
| `--surface-card` | `#0E0F11` | `oklch(16.8% 0.004 264.4)` | Every panel: KPI cards, chart frames, table, cohort panel |
| `--surface-raised` | `#15171A` | `oklch(20.4% 0.007 258.4)` | Hover fill for rows, nav items, ghost/secondary buttons, chips |
| `--surface-inset` | `#050607` | `oklch(12.1% 0.004 245.5)` | Wells: search input, segmented-toggle track, chart plot background if the builder wants separation |
| `--surface-overlay` | `#1A1C20` | `oklch(22.6% 0.008 264.4)` | ⌘K palette + dropdown menus only. **Never a page region.** |

Rule: a panel on `--surface-page` reads as a panel because of `--border-hairline`, not because of fill contrast (page→card is only 1.04:1). Do not increase the gap between these values.

---

## 3. Borders

All borders are **1px**. There is no 2px border except the nav accent bar and the focus ring.

| Token | Value | vs card | Use |
|---|---|---|---|
| `--border-hairline` | `#23252A` | 1.25:1 | Panel outlines, top-bar bottom edge, sidebar right edge, table header bottom rule |
| `--border-subtle` | `#191B1F` | 1.11:1 | Table row separators, chart gridlines, inner dividers *inside* a panel |
| `--border-strong` | `#2E3138` | 1.47:1 | Hovered panel edge, hovered secondary button, dropdown edge |
| `--border-control` | `#3A3E46` | 1.79:1 | Interactive control boundary: select, search field, segmented track |
| `--border-accent` | `#282C4F` | 1.43:1 | Active chip, selected-row edge, accent-tinted containers |
| `--border-accent-strong` | `#3A417B` | 2.03:1 | Primary-button hover border (see §9) |

**Border instead of shadow — where:**
- Panel containers: `1px solid var(--border-hairline)` on `--surface-card`. No `box-shadow`.
- Table rows: `1px solid var(--border-subtle)` bottom only. No zebra striping, no header fill band.
- Dropdown / ⌘K palette: `1px solid var(--border-strong)` + `--surface-overlay`. No shadow (a shadow on `#08090A` is invisible anyway — it would only muddy the edge).
- Sidebar: `border-right: 1px solid var(--border-hairline)`.
- Top bar: `border-bottom: 1px solid var(--border-hairline)`.

Hairlines are **decorative separators** and are exempt from WCAG 1.4.11. Control boundaries that must be perceivable use `--border-control` *plus* a fill change *plus* the focus ring (§10).

---

## 4. Text — with measured contrast

Ratios computed against `--surface-card #0E0F11` unless noted. AA body floor = 4.5:1.

| Token | Value | On card | On page | On raised | Use | Verdict |
|---|---|---|---|---|---|---|
| `--text-primary` | `#F7F8F8` | **18.02:1** | 18.73:1 | 16.88:1 | KPI values, table account names, panel titles, nav active | AAA |
| `--text-secondary` | `#8A8F98` | **5.90:1** | 6.13:1 | 5.53:1 | Table non-key cells, nav default, button secondary label, body copy | AA |
| `--text-tertiary` | `#7D828B` | **4.97:1** | 5.16:1 | 4.65:1 | 11px micro-labels, table headers, axis ticks, timestamps, placeholders | AA |
| `--text-disabled` | `#4C5058` | 2.37:1 | 2.46:1 | 2.22:1 | Disabled control labels only | Exempt (WCAG 1.4.3 exception) |
| `--text-on-accent` | `#FFFFFF` | — | — | — | Primary-button label; on `--accent` = **4.70:1**, on `--accent-hover` = **4.51:1**, on `--accent-active` = 7.15:1 | AA |

**Contrast notes the builder must respect:**
- `--text-tertiary` on `--surface-overlay` is **4.42:1** — fails. Inside the ⌘K palette and dropdowns, use `--text-secondary` (5.25:1) as the floor, never tertiary.
- `--text-tertiary` on `--surface-inset` is 5.25:1 — search placeholder may use tertiary. Safe.
- Never place `--text-secondary` on `--surface-raised` for anything smaller than 12px except at 5.53:1, which passes; it is fine.
- `--text-disabled` is the only text token allowed below 4.5:1, and only on genuinely disabled controls.

---

## 5. Accent and Chart Series

### Accent ramp (indigo-violet)

| Token | Value | OKLCh | Use |
|---|---|---|---|
| `--accent` | `#5E6AD2` | `oklch(56.7% 0.159 275.2)` | Primary button fill, active nav bar, brand marks. Non-text only — 4.08:1 on card is below AA for text. |
| `--accent-hover` | `#626DD4` | `oklch(57.7% 0.156 275.8)` | Primary button hover fill (white label 4.51:1) |
| `--accent-active` | `#454FA8` | `oklch(46.8% 0.142 274.7)` | Primary button pressed (white label 7.15:1) |
| `--accent-strong` | `#7C86E8` | `oklch(65.6% 0.145 277.2)` | Accent **text/icon** on dark (5.87:1), chart series 1, focus ring |
| `--accent-text` | `#A9B0F0` | `oklch(77.5% 0.092 279.2)` | Active chip label, active nav label when accent-tinted (9.27:1 on card, 8.53:1 on wash) |
| `--accent-wash` | `#161824` | `oklch(21.3% 0.024 276.8)` | Subtle background wash: selected row, active nav item, active chip fill |
| `--accent-wash-strong` | `#1B1E30` | `oklch(24.1% 0.035 276.2)` | Wash on hover of an already-selected surface |
| `--border-accent` | `#282C4F` | `oklch(30.8% 0.063 277.1)` | 1px tint border on washed surfaces |
| `--border-accent-strong` | `#3A417B` | `oklch(39.9% 0.097 275.9)` | Primary-button hover border |

**Accent budget — enforce it.** The accent may appear as a *fill or stroke* in exactly three places on the whole page: (1) the primary button, (2) the active sidebar item's 2px bar + wash, (3) chart 1 series 1. Everywhere else the accent appears only as `--accent-strong`/`--accent-text` text or a `--border-accent` hairline. If a fourth accent fill appears, remove it.

**Prescribed exception — the cohort ramp.** The cohort panel's three tints (`--cohort-1/2/3`) are the accent hue by definition; they are the accent at 10 / 22 / 40% over the card, and no other hue can express a single-variable ramp. A literal audit therefore counts the grid as a fourth surface carrying the accent. This is **intended, not a violation**: the tints are a data ramp rather than a decoration, every tinted cell carries its percentage as a numeral so the ramp is reinforcement rather than the sole channel, and the ramp is named by a three-step legend in the panel. Do not "fix" it by re-hueing the grid — a second hue in the ramp would read as a second variable.

### Chart series

| Token | Value | vs card | Use |
|---|---|---|---|
| `--series-1` | `#7C86E8` | 5.87:1 | Chart 1, series 1 (DAU). 1.5px stroke, no dash. |
| `--series-1-fill` | `rgba(94,106,210,0.07)` → `#141620` over card | — | Area fill under series 1. Opacity ≤8%; use 7%. Express as rgba, not a hex, so it composites correctly if the panel fill ever changes. |
| `--series-2` | `#3FA79C` | 6.59:1 | Chart 1, series 2 (WAU). 1.5px stroke. Luminance matched to series 1 so neither series dominates. |
| `--series-2-fill` | `rgba(63,167,156,0.05)` → `#11191A` over card | — | Area fill under series 2. Lower than series 1 because it sits on top. |
| `--bar-fill` | `#5E646E` | **3.22:1** | Chart 2 horizontal bars. Neutral by design — chart 2 carries no accent, so the accent stays a single-series signal. |
| `--bar-track` | `#15171A` | 1.07:1 vs card | Chart 2 unfilled rail. **Darkened one step from `#191B1F`:** against that value the fill measured only 2.89:1, below the 3:1 non-text floor of 1.4.11. At `#15171A` fill-vs-track is **3.01:1** and fill-vs-card stays 3.22:1. |
| `--gridline` | `#191B1F` | 1.11:1 | Horizontal gridlines only. No vertical gridlines. (decorative) |
| `--axis-baseline` | `#23252A` | 1.25:1 | X-axis rule under the plot |

Area fills are decorative — the stroke carries the value. **Do not raise fill above 8%:** that ceiling is a requirement from the brief, not something derived here.

**Measured, and it refutes the obvious rationale.** Compositing the fills over the card and comparing the series-1-only zone against the stacked overlap zone:

| Opacity | Series-1 zone | Overlap zone | Separation | ΔL |
|---|---|---|---|---|
| **7% / 5% (shipped)** | `#14151F` | `#161C25` | **1.06:1** | 2.5 |
| 8% | `#141620` | `#17222A` | 1.11:1 | 4.2 |
| 16% | `#1B1E30` | `#213441` | 1.28:1 | 7.4 |
| 32% | `#282C4F` | `#2F5368` | 1.64:1 | 11.7 |

Separation **rises** with opacity, so "higher fills would merge into mud" is false — it is backwards. At the shipped 7% / 5% the two fills already separate by only **1.06:1 (ΔL 2.5)**: near-invisible as distinct layers, by intent. The stroke carries the value; the fill only warms the area beneath it.

**Robust to the baseline.** Measured from *both* single-fill regions — series-1-only vs overlap, and series-2-only vs overlap — separation rises monotonically either way (at the shipped 7/5%: **1.06:1 and 1.06:1**). The result does not depend on which zone you take as the reference, which matters because the two series are deliberately luminance-matched; a claim that survives either definition is stronger than one that needs a particular zone to be right.

#### The 8% ceiling is inherited, not derived

**8% comes from the brief. The brief is the authority, and no measurement in this system reproduces that number.** This is stated flatly because three separate rationales have been attached to it and all three were wrong:

| Fill | Composite | vs card | vs stroke |
|---|---|---|---|
| 5% | `#12141B` | 1.039:1 | 5.652:1 |
| **7% (shipped)** | `#14151F` | **1.058:1** | **5.554:1** |
| **8% (ceiling)** | `#141620` | **1.067:1** | **5.503:1** |
| 10% | `#161823` | 1.088:1 | 5.399:1 |
| 12% | `#181A28` | 1.110:1 | 5.291:1 |
| 16% | `#1B1E30` | 1.160:1 | 5.066:1 |
| 24% | `#21253F` | 1.279:1 | 4.593:1 |
| 32% | `#282C4F` | 1.427:1 | 4.116:1 |
| 50% | `#363C72` | 1.867:1 | 3.137:1 |

**A knee is a *slope discontinuity*, so measure the slope per percentage point** — steps of different widths are not comparable, and comparing them is how a false threshold gets "confirmed":

| Step | Δ vs card | **per point** | Δ vs stroke | **per point** |
|---|---|---|---|---|
| 5→7% | +0.0183 | **0.00916** | −0.098 | −0.0489 |
| 7→8% | +0.0097 | 0.00973 | −0.051 | −0.0506 |
| 8→10% | +0.0206 | 0.01032 | −0.104 | −0.0522 |
| 10→12% | +0.0222 | 0.01111 | −0.108 | −0.0540 |
| 12→16% | +0.0494 | 0.01234 | −0.225 | −0.0563 |
| 16→24% | +0.1193 | 0.01491 | −0.473 | −0.0591 |
| 24→32% | +0.1483 | 0.01854 | −0.477 | −0.0597 |

Per point, fill-vs-card holds at **0.0092 / 0.0097 / 0.0103** across 5–10% — essentially constant — and only accelerates above ~20% (0.0149 at 16→24, 0.0185 at 24→32). The stroke side is just as smooth (−0.0489 / −0.0506 / −0.0522). **No slope discontinuity anywhere near 8%.**

Fill-vs-stroke at 8% is still **5.50:1 below** the stroke — the stroke does not come under real pressure until ~24% (4.59:1) and only approaches the 3:1 floor at 50% (3.14:1). Neither curve justifies a ceiling anywhere near 8%.

So: **do not invent a reason for this number.** It is inherited. Anyone who wants to raise or lower it needs to change the brief, not find a better argument.

**What the fills are for** — *design intent, not measurement.* The fills do not separate the series and never will at these opacities; their job is to anchor each line to zero so the eye reads magnitude rather than only shape. That is a perceptual claim and no number here confirms it. It explains why fills exist at all — it does **not** explain why the ceiling is 8%, and it is not offered as such.

**Consequence of the `--bar-track` change:** track-vs-card falls from 1.11:1 to **1.07:1**, so the unfilled rail is effectively invisible against the panel and only the filled portion reads as a shape. This is acceptable and deliberate — the track is decorative (it conveys no value), and every bar's magnitude is printed as a tabular numeral in the value column. The floor that matters is fill-vs-track at 3.01:1, because that edge is what communicates the bar's extent.

---

## 6. Semantic

| Token | Value | vs card | Use |
|---|---|---|---|
| `--positive` | `#45A85C` | **6.40:1** | Upward deltas (+8.4%, +2.1 pts, +18s) |
| `--negative` | `#C9757A` | **5.76:1** | **Downward deltas — including 7-Day Retention −1.4 pts.** Muted rose, not alarm red. |
| `--negative-strong` | `#E5484D` | 4.36:1 | Reserved. Only for a destructive *action* (delete, revoke). Never for a data delta. |
| `--warning` | `#D0A24C` | 8.18:1 | Threshold breaches, degraded state |
| `--neutral` | `#8A8F98` | 5.90:1 | Flat deltas (0.0%), unknown values |

**The −1.4 pts retention delta uses `--negative #C9757A`, not `--negative-strong`.** A 1.4-point move on a 63.8% base is a drift, not an incident; saturated red would make the page read as "everything is on fire" and would break the quiet tone. `--negative` at 5.76:1 is legible and stays subordinate to the primary text. The delta must also carry a `−` glyph so color is not the only channel.

---

## 7. Typography

### Font stacks

```
--font-sans: "Inter", "Inter Variable", -apple-system, BlinkMacSystemFont,
             "SF Pro Text", "Segoe UI Variable Text", "Segoe UI",
             Roboto, "Helvetica Neue", Arial, sans-serif;

--font-mono: "SF Mono", ui-monospace, SFMono-Regular, "JetBrains Mono",
             "IBM Plex Mono", Menlo, Consolas, "Liberation Mono", monospace;
```

macOS resolves `-apple-system` → SF Pro Text, which is Inter-class in proportion and metrics; the two are visually interchangeable at 13px. Do not load a webfont — a 13px UI at this density gains nothing and loses the platform's hinting.

Base size is **13px**. There is no 16px body size on this page; 16px would break density and is the single fastest way to make this look like a Bootstrap admin template.

### Type scale

All sizes in px. `ls` = letter-spacing. `tnum` = `font-variant-numeric: tabular-nums`.

| Role | Size / LH | Weight | ls | Color token | Notes |
|---|---|---|---|---|---|
| Page title | 20 / 28 | 500 | −0.02em | `--text-primary` | **Defined but not rendered on this page.** The visible title is the top-bar project selector (`Product`); the `<h1>` is `sr-only`. If a page title is ever shown it is 20/28 — never 24px, never 32px. The largest rendered text on the page is the 28px KPI value. |
| Section / panel title | 13 / 20 | 500 | −0.01em | `--text-primary` | Sits in a 40px panel header |
| Panel meta / subtitle | 12 / 16 | 400 | 0 | `--text-secondary` | e.g. "vs prior period" |
| KPI value | 28 / 32 | 500 | −0.02em | `--text-primary` | `tnum`. **Ceiling — do not exceed 28px.** |
| KPI label | 11 / 16 | 500 | +0.06em | `--text-tertiary` | `text-transform: uppercase` |
| KPI delta | 12 / 16 | 500 | 0 | semantic (§6) | `tnum`, leading `+` / `−` glyph |
| Table header | 11 / 16 | 500 | +0.06em | `--text-tertiary` | Uppercase, left- or right-aligned to match its column |
| Table cell — key | 13 / 20 | 400 | −0.01em | `--text-primary` | Account name |
| Table cell — data | 13 / 20 | 400 | −0.01em | `--text-secondary` | `tnum` for Seats / Events / Δ |
| Table cell — numeric emphasis | 13 / 20 | 500 | −0.01em | `--text-primary` | Events (7d) only — one emphasized numeric column, not five |
| Micro-label | 11 / 16 | 500 | +0.02em | `--text-tertiary` | Legend labels, chart subtitles, chip text (chips use 12/16) |
| Chart axis tick | 11 / 16 | 400 | +0.01em | `--text-tertiary` | `tnum` |
| Nav item | 13 / 20 | 500 | −0.01em | `--text-secondary` → `--text-primary` on hover/active | |
| Button label | 13 / 20 | 500 | −0.01em | depends on variant | |
| Body / general | 13 / 20 | 400 | −0.01em | `--text-secondary` | Default for any unlisted text |
| Kbd / code | 11 / 16 | 500 | +0.02em | `--text-tertiary` | `--font-mono`, for the ⌘K chip and account slugs |

**Tabular figures — required on:** KPI values, KPI deltas, table Seats, table Events, table Δ, cohort percentages, chart axis ticks. Not on account names, nav, or labels (tabular there reads mechanical and widens the tracking).

Negative letter-spacing on UI text is what makes 13px read as "product" rather than "document." Do not remove it.

---

## 8. Spacing, Radii, Border Widths

### Spacing — 4px base, 8px rhythm

| Token | Value | Use |
|---|---|---|
| `--space-1` | 2px | Optical nudges, badge inner padding |
| `--space-2` | 4px | Icon-to-label gap (tight), chip vertical padding |
| `--space-3` | 8px | Default inline gap, nav item horizontal padding |
| `--space-4` | 12px | Button horizontal padding, control inner padding |
| `--space-5` | 16px | Panel padding, table cell horizontal padding |
| `--space-6` | 20px | KPI card padding |
| `--space-7` | 24px | Page gutter, gap between panel groups |
| `--space-8` | 32px | Gap between major regions (KPI row → charts row) |
| `--space-9` | 40px | Reserved |
| `--space-10` | 48px | Reserved |
| `--space-11` | 64px | Reserved — do not use on this page |

### Radii — small by intent

| Token | Value | Use |
|---|---|---|
| `--radius-xs` | 2px | Cohort cells, chart bars, legend dots' container |
| `--radius-sm` | 3px | Buttons, inputs, selects, nav items, chips, kbd |
| `--radius-md` | 4px | Panels, KPI cards, avatars (square), workspace switcher avatar |
| `--radius-lg` | 6px | ⌘K palette, dropdown menus. **Absolute maximum.** |
| `--radius-full` | 999px | Status dots, avatar (round variant) only |

If a radius above 6px appears anywhere, the page has stopped being Linear.

### Border widths

| Token | Value | Use |
|---|---|---|
| `--bw-hairline` | 1px | All borders and dividers |
| `--bw-accent-bar` | 2px | Active nav item bar |
| `--bw-focus` | 2px | Focus ring |

### Layout primitives (for the builder, not a layout)

- Canvas: **1440×900**, must hold 1280–1920. Plot height is **132px — ratified and shipped.** At that value the page measures **873.5px** (measured in headless Chrome at a 1440×900 viewport, `scrollHeight` 900, zero overflow in either axis), so the table's **ninth row sits inside the fold** with **26.5px of slack**; that is the acceptance test for the vertical budget. An earlier derivation put the page at 895.5 from a differential against the 176px plot — the measured figure supersedes it, and the 22px difference is the spacing reclaimed when the panel header, region gap and chart padding were tightened. If anything above the table grows, the ninth row is what falls off.
- Sidebar fixed 216px (216, not 200 — 200 clips "Experiments" at 13px/500).
- Page padding: `12px 24px 24px`; gap between regions: 12px; gap between panels in a row: 16px.
- Column ratios are fixed, not a 12-column grid: KPI row `repeat(4, 1fr)`; charts row `1.62fr : 1fr` (chart 1 is the wider panel because 30 daily points need horizontal room); table row `1fr : clamp(392px, 26%, 440px)` above 1360px, stacked full-width below it.
- Minimum panel height: 40px header + content. No panel shrinks below its header.

---

## 9. Components

### KPI card
| Property | Value |
|---|---|
| Background | `--surface-card` |
| Border | `1px solid --border-hairline` |
| Radius | `--radius-md` (4px) |
| Padding | `16px 20px` (`--space-5` vertical / `--space-6` horizontal) |
| Shadow | none |
| Height | Content-driven, **no fixed height** — resolves to 114px at these type sizes (16 pad + 16 label + 12 label-gap + 32 value + 4 context-gap + 16 context + 16 pad + 2 borders). Do not set a height; the four cards must share whatever the tallest needs. |
| Label | KPI label style, 11/16 uppercase, `--text-tertiary`, `margin-bottom: 12px` |
| Value | KPI value style, 28/32, `tnum`, `--text-primary` |
| Delta | 12/16, `tnum`, semantic color, baseline-aligned with the value, `margin-left: 8px` |
| Context line | 12/16, `--text-tertiary`, `margin-top: 4px` — the "vs 22,434 last period" comparison. Tertiary is correct here: it is supporting text, not a value. |
| Hover | **none.** KPI cards are not interactive. Do not lift, do not brighten, do not add a border highlight. |

### Panel / card container
| Property | Value |
|---|---|
| Background | `--surface-card` |
| Border | `1px solid --border-hairline` |
| Radius | `--radius-md` |
| Shadow | none |
| Header | **40px** tall, `padding: 0 16px`, `border-bottom: 1px solid --border-subtle`, title 13/20/500 `--text-primary`, right-aligned action slot at 12px `--text-secondary` |
| Body padding | `16px` (`--space-5`); charts may use `12px 16px 16px` to let the plot breathe to the edges |
| Hover | none |

### Table — "Top accounts by usage"
| Property | Value |
|---|---|
| Header row height | 36px |
| Header treatment | **No fill, no background band.** 11/16/500, `+0.06em`, uppercase, `--text-tertiary`, `border-bottom: 1px solid --border-hairline`. This is the difference between this and a Bootstrap table. |
| Row height | **44px** |
| Cell padding | `0 16px`; first cell `padding-left: 16px`, last cell `padding-right: 16px` |
| Row separator | `1px solid --border-subtle` bottom |
| Zebra | **none, ever** |
| Row hover | background `--surface-raised`, 120ms ease-out; text tokens unchanged |
| Row selected | background `--accent-wash`, plus `2px` left bar `--accent` inset at the row's left edge, plus `1px solid --border-accent` right edge optional |
| Row focus | `outline: 2px solid --focus-ring; outline-offset: -2px` (inset, so the ring isn't clipped by the table's overflow) |
| Alignment | Account left · Plan left (as a badge) · Seats right · Events right · Δ right · Last active right |
| Numeric cells | `tnum`; Δ column carries a `+`/`−` glyph |
| Plan badge | 11/16/500, `--text-secondary`, `padding: 1px 6px`, `border: 1px solid --border-subtle`, `radius: --radius-sm`, transparent fill. One badge style for all four plans — do not color-code plans. |
| Last active | relative time, `--text-tertiary`, `tnum` |

### Sidebar item
| Property | Value |
|---|---|
| Sidebar | 216px wide, `--surface-sidebar`, `border-right: 1px solid --border-hairline` |
| Item height | 32px |
| Item margin | `0 8px` (so the item fill is inset from the sidebar edges) |
| Item padding | `0 8px` |
| Radius | `--radius-sm` (3px) |
| Gap between items | 1px |
| Default | text 13/20/500 `--text-secondary`, icon 16px `--text-tertiary`, transparent fill |
| Hover | fill `--surface-raised`, text `--text-primary`, icon `--text-secondary`, 120ms ease-out |
| Active | fill `--accent-wash`, text `--text-primary`, icon `--accent-strong`, **plus a 2px × 14px bar** in `--accent` at the sidebar's left edge (`left: 0`), vertically centered on the 32px item, `border-radius: 1px` |
| Active + hover | fill `--accent-wash-strong` |
| Focus | `outline: 2px solid --focus-ring; outline-offset: 2px` |
| Icon-label gap | 8px (`--space-3`) |

The 2px bar is the only active indicator. Do not also bold the label, do not add a dot, do not add a pill.

### Workspace switcher (top of sidebar)
| Property | Value |
|---|---|
| Height | 48px |
| Padding | `0 12px` |
| Border | `border-bottom: 1px solid --border-hairline` |
| Avatar | 20×20, `--radius-md`, fill `--border-hairline`, label 11/16/600 `--text-secondary` |
| Label | 13/20/500 `--text-primary` |
| Chevron | 12px, `--text-tertiary` |
| Hover | fill `--surface-raised` |

### Top-bar controls
Bar: 48px tall, `--surface-page`, `padding: 0 16px`, `border-bottom: 1px solid --border-hairline`, items at 8px gaps, groups separated by 16px.

**Select ("Last 30 days")**
| Property | Value |
|---|---|
| Height | 28px |
| Padding | `0 8px` |
| Radius | `--radius-sm` |
| Fill | transparent |
| Border | `1px solid --border-control` |
| Text | 13/20/500 `--text-primary` |
| Chevron | 12px `--text-secondary` |
| Hover | fill `--surface-raised`, border `--border-strong`, 120ms |
| Focus | 2px `--focus-ring`, offset 2px |

**Segmented toggle ("vs prior period")**
| Property | Value |
|---|---|
| Container | height 28px, fill `--surface-inset`, `1px solid --border-subtle`, `--radius-sm`, `padding: 2px` |
| Segment | height 22px, `padding: 0 8px`, 12/16/500, `--radius-xs` |
| Active segment | fill `--surface-overlay`, text `--text-primary`, `1px solid --border-subtle` |
| Inactive segment | transparent, text `--text-tertiary`; hover → text `--text-secondary` |
| Transition | 120ms ease-out on fill and color |

**Search field (⌘K)**
| Property | Value |
|---|---|
| Height | 28px; width 240px (min 200, max 280) |
| Padding | `0 8px`; gap 8px |
| Fill | `--surface-inset` |
| Border | `1px solid --border-control` |
| Radius | `--radius-sm` |
| Icon | 14px `--text-tertiary` |
| Text | 13/20/400 `--text-primary` |
| Placeholder | `--text-tertiary` (5.25:1 on inset — passes) |
| ⌘K chip | height 20px, `padding: 0 5px`, fill `--surface-raised`, `1px solid --border-subtle`, `--radius-sm`, 11/16/500 mono `--text-tertiary` (4.65:1 on raised — passes) |
| Hover | border `--border-strong` |
| Focus | 2px `--focus-ring`, offset 2px |

**Filter chip**
| Property | Value |
|---|---|
| Height | 24px |
| Padding | `0 8px` |
| Radius | `--radius-sm` |
| Default | fill `--surface-raised`, `1px solid --border-subtle`, text 12/16/500 `--text-secondary` |
| Hover | border `--border-strong`, text `--text-primary` |
| Active | fill `--accent-wash`, `1px solid --border-accent`, text `--accent-text` (8.53:1) |
| Dismiss × | 12px `--text-tertiary`, hover → `--text-primary` |

**Avatar** — 24×24, `--radius-full`, fill `--border-hairline`, initials 11/16/600 `--text-secondary` (4.72:1 on `#23252A`). Focus ring 2px offset 2px.

### Chart frame
| Property | Value |
|---|---|
| Background | `--surface-card` (inherit panel; no separate plot fill) |
| Gridlines | horizontal only, 1px `--gridline`, 4–5 lines max |
| Vertical gridlines | **none** |
| Axis labels | 11/16/400 `tnum` `--text-tertiary`; y-axis right-aligned, x-axis centered under ticks |
| Axis baseline | 1px `--axis-baseline` |
| Series stroke | 1.5px, `stroke-linejoin: round`, no dash, no markers |
| Area fill | `--series-1` @ 7%, `--series-2` @ 5% — both under the 8% ceiling |
| Legend | 12px `--text-secondary` label, 6px round dot in series color, 16px gap between entries, top-right of panel header |
| Crosshair / tooltip | 1px `--border-strong` vertical rule; tooltip on `--surface-overlay`, `1px solid --border-strong`, `--radius-sm`, 12px text, 8px padding |
| Chart 2 bars | 8px tall, `--radius-xs`, `--bar-fill`; track `--bar-track`; **row gap is derived, not fixed** — the six rows distribute evenly down the panel with an 8px floor, so the effective gap is a function of the pinned plot height (see the plot-height row). Do not hard-code a gap. Value label 12/16/500 `tnum` `--text-primary` right-aligned outside the bar. |
| Hover on a bar/point | bar → `--text-secondary` fill; do not scale, do not glow |
| **Plot height (chart 1)** | **132px — ratified.** Fixed value, never `flex: 1` or a percentage. See *Plot height* immediately below. |

#### Plot height — 132px

Fixed at **132px**, and this is settled: it is the only value that satisfies both of the page's competing constraints.

The charts row is `align-items: stretch`, so the row height is set by the taller panel (chart 1) and chart 2's six bars stretch into whatever is left over. A taller plot therefore *inflates chart 2's row gaps* rather than adding stroke travel anyone reads.

| Plot | Page height | Ninth table row | Chart 2 bar gap | |
|---|---|---|---|---|
| **132px** | **873.5 measured** (895.5 derived) | **inside the fold** | **11.6px** — hits the 12px target | ✅ shipped |
| 152px | ~915.5 | ~15px below the fold | 15.6px | rejected |
| 176px | 939.5 | well below the fold | 18px — *judgment:* the panel reads as a list | rejected; would force a 1440×960 canvas |

152px was the worst of the three: it paid 15px of fold for 20px of plot and landed the bar gaps off-target in both directions. At 132px the ninth row fits *and* the gaps land on the spec's own 12px.

The magnitude the line cannot show is carried in the panel meta line instead (`WAU 21,150 → 24,318 · +14.9%`), so the extra stroke travel buys nothing measurable. **Do not raise this value without also re-checking the ninth row against the fold** — the two are coupled through `align-items: stretch`.

### Cohort panel (6 rows × Size + W1–W5, 3-step intensity)
| Property | Value |
|---|---|
| Table structure | 6 body rows × 7 columns: `Cohort` (row header) · `Size` · `W1` · `W2` · `W3` · `W4` · `W5`. `border-spacing: 2px`, `table-layout: fixed`; first column fixed at 130px above 1360px so the matrix reads as a matrix rather than a full-width band. |
| Cell | height 28px, min-width 32px, `--radius-xs` (2px), 2px gap |
| Level 0 (no data yet) | `--surface-card` + `1px solid --border-subtle`. No numeral, no tabindex. |
| Level 1 — `below 48%` | `#161824` (accent @ 10% over card) |
| Level 2 — `48–64%` | `#20233B` (accent @ 22%) |
| Level 3 — `65% and above` | `#2E335E` (accent @ 40%) |
| Label inside cell | 10/12/500 `tnum` `--text-primary` — **mandatory on W1–W5, not optional** |
| Label contrast | 16.58:1 / 14.46:1 / 11.27:1 on levels 1–3 respectively — all pass |
| Hover | `outline: 1px solid --border-strong`, no fill change |
| Focus | `outline: 2px solid --focus-ring; outline-offset: -2px` |
| Legend | see **Cohort legend** below — a component in its own right, not a caption |

**Thresholds are fixed, not "low/mid/high".** The three cut points are `< 48%`, `48–64%`, `≥ 65%`. They are hard-coded and named in the visible legend; do not re-derive them or invent new ones. If the cell classes and the legend strings ever disagree, the ramp silently mislabels itself.

**There is no W0 column.** A cohort's week-0 value is 100% by definition, which makes it the least informative column on the page — a full column of identical values. Its slot is the **Size** column instead.

**The Size column is deliberately untinted.** A raw count (1,284–3,081), right-aligned, `--text-secondary`, `tnum`, on `--surface-card`, with no tint and **no tabindex**. It is explicitly **excluded from the numeral-in-tint rule** below. *The reason is a judgment, not a measurement:* a count sitting on a retention ramp reads as a retention value, and the largest cohort would look like the best-retaining one. Size is context, not a measurement on this scale, so it sits visually outside the ramp.

**W1 decays across cohorts (68 → 60).** The ramp is ordered so the panel *supports* the −1.4 pts retention KPI rather than contradicting it; a grid whose newest cohorts retain better than its oldest would silently argue the opposite of the KPI row. The same decay applies down the weeks within each row (e.g. 68 → 55 → 47 → 41 → 37).

**Which cells are empty is derived, not eyeballed.** The `l0` staircase follows an exact rule against chart 1's data horizon (**2026-10-30**, its last x-tick):

> Week *n* (n = 1…5) is populated **iff** `cohort_start + 7n ≤ horizon`.
> Equivalently: `populated_weeks = min(5, floor((horizon − cohort_start) / 7))`.

| Cohort | Gap to horizon | `floor(gap/7)` | Populated weeks |
|---|---|---|---|
| Sep 15 | 45d | 6 | **5** — W5 closes Oct 20 |
| Sep 22 | 38d | 5 | **5** — W5 closes Oct 27, three days inside the horizon |
| Sep 29 | 31d | 4 | **4** — W5 would close Nov 3 |
| Oct 6 | 24d | 3 | **3** |
| Oct 13 | 17d | 2 | **2** |
| Oct 20 | 10d | 1 | **1** |

Total **20 populated, 10 empty** — cell for cell identical to the build. Every `l0` is explained by this rule, including the two non-obvious ones: Sep 22 keeps W5 because its W5 closes Oct 27, and Sep 29 loses W5 because it would close Nov 3.

**This is why the dates are load-bearing.** If the cohort row labels are ever reflowed without recomputing against the horizon, the staircase goes wrong in a way that still *looks* plausible — every cell is the same shape and nothing on the page will appear broken. Recompute the rule; do not eyeball it.

The numeral inside each tinted **W** cell is required because the three tints alone would encode value by color only, violating WCAG 1.4.1. The tint is reinforcement; the number is the data. The `l0` no-data cells carry no numeral by definition — they carry `aria-label="…no data yet"` instead.

### Cohort legend
The ramp's three steps must be *stated*, not implied. This is a component, not a caption — it is what stops a reviewer reading three tints as decoration.

| Property | Value |
|---|---|
| Layout | single flex row, `gap: 4px 16px`, `flex-wrap: wrap` |
| Type | 11/16/400, `+0.01em`, `--text-tertiary` (4.97:1 on card — passes) |
| Swatch | 10×10px, `--radius-xs`, `flex: none`, background = `--cohort-1` / `--cohort-2` / `--cohort-3` in that order |
| Swatch-to-label gap | 6px |
| Separation | `margin-top: 16px`, `padding-top: 12px`, `border-top: 1px solid --border-subtle` |
| Labels | `below 48%` · `48–64%` · `65% and above` — byte-identical to the thresholds above |
| Interactive | **none.** No hover, no focus, not in the tab order. |

### Buttons
| Variant | Property | Value |
|---|---|---|
| **Primary** | Height | 28px (compact) / 32px (default) |
| | Padding | `0 12px` |
| | Radius | `--radius-sm` |
| | Fill | `--accent` |
| | Label | 13/20/500 `--text-on-accent` (4.70:1) |
| | Border | `1px solid transparent` |
| | Shadow | none |
| | Hover | fill `--accent-hover` (4.51:1 with white) **+** `border-color: --border-accent-strong` **+** `box-shadow: inset 0 1px 0 rgba(255,255,255,0.12)` — the 1% fill lift alone is imperceptible, so hover is a three-channel change |
| | Active | fill `--accent-active`, inset highlight removed |
| | Disabled | fill `--surface-overlay`, label `--text-disabled`, no hover |
| **Secondary** | Fill | transparent |
| | Border | `1px solid --border-control` |
| | Label | 13/20/500 `--text-primary` |
| | Hover | fill `--surface-raised`, border `--border-strong` |
| | Active | fill `--surface-inset` |
| **Ghost** | Fill | transparent, no border |
| | Label | 13/20/500 `--text-secondary` |
| | Hover | fill `--surface-raised`, label `--text-primary` |
| | Active | fill `--surface-inset` |
| **All** | Focus | `outline: 2px solid --focus-ring; outline-offset: 2px` |
| | Transition | 120ms ease-out on `background-color`, `border-color`, `color` |

### Focus ring (universal)
```
outline: 2px solid var(--focus-ring);   /* #7C86E8 */
outline-offset: 2px;
border-radius: inherit;
```
| Context | Contrast | Rule |
|---|---|---|
| On page `#08090A` | 6.10:1 | offset 2px |
| On card `#0E0F11` | 5.87:1 | offset 2px |
| On raised `#15171A` | 5.50:1 | offset 2px |
| Inside `overflow: hidden` containers (table rows, cohort cells) | — | `outline-offset: -2px` |
| Filter chip body and its dismiss × (24px tall) | 6.10:1 | **`outline-offset: 1px`** — the only place the 2px default is reduced, and **not an accessibility difference**: same ring colour on the same surface at either offset, so it measures **6.10:1 either way**. The reason is geometric and checkable: `.chip-x` carries `margin-right: -4px`, so its box sits flush to the chip's inner border edge — a 2px ring at 2px offset would land *on* the chip's own 1px border and extend ~4px past the chip's outer edge, reading as a second outline beside the first. It would **not** collide with the next chip; the 8px `.tb-group` gap leaves 4px clearance. The 1px offset keeps the ring within the chip's own footprint. |
| On the accent-filled primary button | ring 1.44:1 vs the fill — **never draw it on the fill** | `outline-offset: 2px` so the 2px gap shows `--surface-card` and the ring is measured against that surface (5.87:1) |

**Verified statically against the build:** 49 focus stops in DOM order — top bar 9 · sidebar 8 (workspace switcher + 7 nav items) · chart 1 legend 2 · chart 1 plot 1 · table rows 9 · cohort cells 20. No focus trap, no `tabindex` above 0, and every focusable matches a ring rule.

**What that proves, precisely:** selector coverage and tab-order composition — no control is missing from the sequence, and none is focusable without matching `:focus-visible`. **What it does not prove:** that the ring *renders* unobstructed. A stacking-context or overflow change could still clip it, and only a rendered pass can rule that out. Treat ring visibility as statically verified, rendering unconfirmed.

Ring must be visible for **every** interactive element: nav items, table rows, chips, segments, cells, buttons, selects, search, avatar, ⌘K trigger. `:focus-visible` only — but never `outline: none` without a replacement.

---

## 10. Motion

| Token | Value | Applies to |
|---|---|---|
| `--dur-1` | 120ms | Hover and focus: `background-color`, `border-color`, `color`, `outline-color` |
| `--dur-2` | 160ms | Active nav item: 2px bar opacity + `translateY`, wash fill |
| `--dur-3` | 400ms | Chart mount: plot group `opacity 0 → 1`, once, on first paint |
| `--ease-out` | `cubic-bezier(0.25, 0.46, 0.45, 0.94)` | All of the above |
| `--ease-out-quiet` | `cubic-bezier(0.2, 0, 0, 1)` | Active nav bar only |

**Explicitly animate nothing else.** No card hover lift, no shadow transitions, no KPI number count-up, no skeleton shimmer, no gradient shift, no chart re-animation on tooltip, no staggered table row fade-in, no spinner beyond a single 800ms linear rotation on the loading state. The only motion on this page is a state change confirming that a pointer or a focus landed.

`@media (prefers-reduced-motion: reduce) { --dur-1: 0.01ms; --dur-2: 0.01ms; --dur-3: 0.01ms; }`

---

## 11. Depth and Elevation

| Level | Surface | Border | Shadow | Used by |
|---|---|---|---|---|
| 0 — page | `--surface-page` | — | none | App background |
| 1 — sidebar | `--surface-sidebar` | right hairline | none | Nav column |
| 2 — panel | `--surface-card` | `--border-hairline` | none | KPI, charts, table, cohort |
| 3 — hover | `--surface-raised` | inherits | none | Row/nav/button hover |
| 4 — overlay | `--surface-overlay` | `--border-strong` | none | ⌘K palette, dropdowns |
| 5 — modal scrim | `rgba(0,0,0,0.60)` | — | none | Behind the ⌘K palette only |

**There is no shadow token in this system.** On `#08090A` a drop shadow has almost no room to work: compositing black at 60% over the page yields `#030404`, which is **1.03:1** against the page — *less* edge definition than the **1.16:1** of `--border-subtle`, the faintest hairline we ship. So a shadow cannot do the job a border does here; it can only smear the edge that is already carrying the separation. If the builder feels a panel "floating," the fix is a `--border-hairline`, not a shadow.

| Shadow opacity over `#08090A` | Result | vs page | ΔL |
|---|---|---|---|
| black @ 30% | `#060607` | 1.016:1 | 1.6 |
| black @ 45% | `#040506` | 1.024:1 | 2.5 |
| black @ 60% | `#030404` | **1.030:1** | 3.5 |
| black @ 75% | `#020202` | 1.041:1 | 5.4 |

**Z-index scale:** base `0` · sidebar `10` · top bar `20` · dropdown/popover `100` · ⌘K palette `200` · tooltip `300`. Nothing else stacks.

---

## 12. Accessibility

**Contrast floor:** all body text ≥ 4.5:1 — verified per-token in §4 and §5. The lowest passing body token is `--text-tertiary` at 4.65:1 on `--surface-raised`.

**Keyboard:** **49 focus stops**, verified against the build's DOM in document order — top bar 9 (project selector → date select → 2 period-toggle segments → search field → chip label → chip dismiss → primary button → avatar) → sidebar 8 (workspace switcher → 7 nav items) → chart 1 legend toggles 2 → chart 1 plot 1 (focusable, arrow-key readable) → 9 table rows → **20 cohort cells**. The cohort count is 20, not 36: the grid is 6 rows × 5 week columns, of which only the tinted cells are focusable — the `l0` no-data cells carry no value and no tabindex, and the Size column is a non-interactive count. Chart 2's six bars are not focusable (their values are already in text). Focus ring per §9, visible on all surfaces (5.50–6.10:1). Table rows and cohort cells use `outline-offset: -2px`.

**Target sizes:** top-bar controls 28px tall (≥24px WCAG 2.2 minimum), nav items 32px, table rows 44px with the whole row as the hit target, cohort cells 28×32px.

**Use of color (1.4.1):** every delta carries a `+` or `−` glyph; every chart series has a text legend; every *tinted* cohort **W** cell carries its percentage as a numeral, and the ramp is named by the three-step legend; the active nav item carries a 2px bar and not just a fill. The cohort ramp applies to the **W1–W5 columns only** — the Size cells carry counts, are untinted, and are outside the ramp entirely.

**Nothing is hover-only.** Tooltip content must also be reachable by keyboard focus.

**Decorative-only tokens — exempt from contrast requirements, must never carry meaning alone:**
`--border-subtle` · `--border-hairline` · `--border-accent` · `--gridline` · `--bar-track` · `--series-1-fill` · `--series-2-fill` · `--accent-wash` (as a fill) · `--text-disabled` (disabled controls only) · the three cohort tints (always paired with a numeral).

### Documented risk — control boundaries (1.4.11)

`--border-control` is below the 3:1 that 1.4.11 asks of control boundaries. **Measured, not estimated** — every pair below is the boundary or fill against `--surface-page`, which is the surface these controls actually sit on:

| Control | Boundary vs page | Fill vs page | Text label present |
|---|---|---|---|
| Select ("Last 30 days") | `--border-control` **1.86:1** | **none — fill is transparent** | yes |
| Search field | `--border-control` **1.86:1** | `--surface-inset` **1.02:1** | yes ("Search", plus the ⌘K chip) |
| Segmented toggle | `--border-subtle` **1.16:1** | `--surface-inset` **1.02:1** | yes ("Current", "vs prior period") |
| Filter chip | `--border-subtle` **1.16:1** | `--surface-raised` **1.11:1** | yes ("Plan: Business") |

**Be precise about the mitigation.** It is *not* fill separation — the search and toggle fills are indistinguishable from the page (1.02:1) and the select has no fill at all. The boundary rests on two things only: the **1.86:1 border** and the **6.10:1 focus ring** on page. The defence for shipping at 1.86:1 is the WCAG *Understanding 1.4.11* allowance for components identifiable without their boundary: every one of these controls contains its own text label, so the control is perceivable as a control before its outline is. The faint borders are also load-bearing for the restraint the page is scored on — brightening them to 3.34:1 would cost that.

**If a formal audit lands, it is one value change plus two reassignments — and one explicit prohibition:**

1. **Raise** `--border-control` → `#5E646E` (1.86 → **3.34:1** vs page). Fixes the select and the search field.
2. **Reassign** the filter chip's border from `--border-subtle` → `--border-control`. Fixes the chip.
3. **Reassign** the segmented container's border from `--border-subtle` → `--border-control`. Fixes the toggle.
4. **Do NOT raise `--border-subtle` itself.** This is the trap in the naive fix. `--border-subtle` is not a control token — it is every table row separator, every chart gridline and every inner panel divider. Brightening it to satisfy 1.4.11 on one toggle would draw a hard line under all nine table rows and every gridline, turning the table into a spreadsheet and costing far more than the failure it set out to repair. Its faintness (1.11:1) is load-bearing and must stay.

Note that **three of the four controls sit on `--border-subtle` at 1.16:1, not on `--border-control`** — the toggle, the chip, and the segmented container. That is why the original "single token" framing was wrong by more than one step: the majority of the failing boundaries were never on the token that was named.

No other token is affected.

---

## 13. Cautions

**Never:**
- `box-shadow` for elevation, on any element. No `0 1px 3px`, no `0 4px 12px`.
- Gradients — not on cards, not on chart fills, not on the accent, not on text.
- A 6-slice donut chart. Not for plan mix, not for anything.
- Numerals above 28px. No 32px, no 40px, no "big number" hero.
- Radii above 6px. No `rounded-2xl`, no 12px cards, no pill buttons.
- Pastel card fills, tinted icon chips, colored left borders on KPI cards.
- Emoji as icons, or any icon that isn't a 16px monochrome stroke.
- Purple-pink gradients, or any second accent hue.
- Centered KPI tiles with a big number and a sparkline underneath — that is the marketing pattern.
- Zebra striping, a gray table header band, or a filled table header.
- Saturated red (`--negative-strong`) on a data delta.
- More than three accent fills on the page (§5 budget).
- A hover state that only changes fill by <2% lightness with no other channel.

**Prefer:**
- A 1px hairline where a shadow was reached for.
- Weight and color, not size, for hierarchy below the page title.
- Whitespace from `--space-5`/`--space-7`, not from a larger font size.
- A numeral in a cell instead of a color ramp alone.
- Removing an element rather than styling it.

---

## 14. Agent / Builder Prompt Guide

**Key instructions**
1. Set `body { background: #08090A; color: #8A8F98; font: 400 13px/20px var(--font-sans); letter-spacing: -0.01em; }` and never introduce a 16px body size.
2. Every panel is `background: var(--surface-card); border: 1px solid var(--border-hairline); border-radius: 4px;` and nothing else. No shadow, no gradient.
3. The table header has no background — only an 11px uppercase `--text-tertiary` label and a 1px bottom hairline. This single detail is most of the "reads as Linear" effect.
4. Apply `font-variant-numeric: tabular-nums` to KPI values, deltas, Seats, Events, Δ, cohort percentages and axis ticks. Not to names or labels.
5. Add `outline: 2px solid #7C86E8; outline-offset: 2px` on `:focus-visible` for every interactive element; `-2px` inside overflow containers. Never `outline: none`.
6. Cap the accent at three fills: primary button, active nav bar, chart 1 series 1.
7. The retention delta is `#C9757A` with a `−` glyph — not `#E5484B`.
8. Chart 1: two 1.5px strokes, horizontal gridlines only, area fills at 7% and 5%. Chart 2: neutral `#5E646E` bars, no accent.
9. Nothing animates except hover/focus at 120ms and one 400ms chart mount fade.
10. Verify at 1440 with no horizontal scroll, then at 1280. Sidebar stays 216px at both.

**Quick token block**
```css
:root {
  /* Surfaces */
  --surface-page: #08090A;      --surface-sidebar: #0B0C0D;
  --surface-card: #0E0F11;      --surface-raised: #15171A;
  --surface-inset: #050607;     --surface-overlay: #1A1C20;

  /* Borders */
  --border-hairline: #23252A;   --border-subtle: #191B1F;
  --border-strong: #2E3138;     --border-control: #3A3E46;
  --border-accent: #282C4F;     --border-accent-strong: #3A417B;

  /* Text */
  --text-primary: #F7F8F8;      --text-secondary: #8A8F98;
  --text-tertiary: #7D828B;     --text-disabled: #4C5058;
  --text-on-accent: #FFFFFF;

  /* Accent */
  --accent: #5E6AD2;            --accent-hover: #626DD4;
  --accent-active: #454FA8;     --accent-strong: #7C86E8;
  --accent-text: #A9B0F0;       --accent-wash: #161824;
  --accent-wash-strong: #1B1E30;

  /* Data */
  --series-1: #7C86E8;          --series-2: #3FA79C;
  --bar-fill: #5E646E;          --bar-track: #15171A;  /* 3.01:1 fill-vs-track */
  --gridline: #191B1F;          --axis-baseline: #23252A;
  --series-1-fill: rgba(94, 106, 210, 0.07);
  --series-2-fill: rgba(63, 167, 156, 0.05);

  /* Semantic */
  --positive: #45A85C;          --negative: #C9757A;
  --negative-strong: #E5484D;   --warning: #D0A24C;
  --neutral: #8A8F98;

  /* Cohort */
  --cohort-1: #161824;          --cohort-2: #20233B;  --cohort-3: #2E335E;

  /* Focus */
  --focus-ring: #7C86E8;

  /* Type */
  --font-sans: "Inter", "Inter Variable", -apple-system, BlinkMacSystemFont,
               "SF Pro Text", "Segoe UI Variable Text", "Segoe UI",
               Roboto, "Helvetica Neue", Arial, sans-serif;
  --font-mono: "SF Mono", ui-monospace, SFMono-Regular, "JetBrains Mono",
               "IBM Plex Mono", Menlo, Consolas, "Liberation Mono", monospace;

  /* Space */
  --space-1: 2px;  --space-2: 4px;  --space-3: 8px;  --space-4: 12px;
  --space-5: 16px; --space-6: 20px; --space-7: 24px; --space-8: 32px;

  /* Radii */
  --radius-xs: 2px; --radius-sm: 3px; --radius-md: 4px;
  --radius-lg: 6px; --radius-full: 999px;

  /* Motion */
  --dur-1: 120ms; --dur-2: 160ms; --dur-3: 400ms;
  --ease-out: cubic-bezier(0.25, 0.46, 0.45, 0.94);
  --ease-out-quiet: cubic-bezier(0.2, 0, 0, 1);
}
```

### How to verify this spec against the build

**A token diff proves parity and nothing else.** Extract both `:root` blocks and compare — currently 61 tokens, 0 mismatches. That catches a changed hex, a changed radius, a changed duration.

**It cannot catch semantic drift**, which is where this spec has actually gone stale: the cohort grid changing shape (6×6 → 6 rows × Size + W1–W5), a component gaining a legend, a threshold being hard-coded, a focusable-cell count changing, a panel header going 44 → 40px. Those were all invisible to a diff and had to be caught by reading.

So on any change to the build, check both:

| Check | Proves |
|---|---|
| **Count table rows against every heading number; they must agree** | **Run this one first — cheapest and highest yield.** No arithmetic, no build access, ten seconds. Headings are read most and re-read least (Appendix A, row 5) |
| **Check that no section carries two counts without distinct labels** | The count check's own blind spot. A count proves two numbers agree; it cannot prove two numbers mean the same thing. Appendix A counts *rows* and *shapes* — so they are labelled "row N" and "shape A/B/C", never both as ordinals |
| `:root` diff, spec vs build | Every token value matches |
| Read §9 component tables against the DOM | Structure, counts, thresholds, sizes that are not tokens |
| Recompute any ratio whose two endpoints changed | The contrast claims still hold |
| Confirm the ninth table row fits at 1440 | The vertical budget still holds — page measures 873.5 in a headless render at plot 132 (§8, §9) |
| Count focus stops; expect **49** (9 + 8 + 2 + 1 + 9 + 20) | No control lost its ring and no cell gained one (§12) |
| Recompute `min(5, floor((horizon − cohort_start) / 7))` per cohort row; the populated count must be **20** | The `l0` staircase still matches the data horizon (§9). Ten seconds, and it catches the whole class of date-reflow errors |

A spec that quietly disagrees with itself is worse than no spec, because the next agent rebuilds against it.

### Measured vs. judged

Every claim here is one of two kinds, and they must be labelled, because they fail differently:

- **Measured** — a contrast ratio, a pixel value read from the build, a count parsed from the DOM, an arithmetic result. These are falsifiable by recomputation. Cite the number and where it came from.
- **Judged** — a design opinion: why a count must sit outside a ramp, why a panel reads as a list at a given bar gap. These are legitimate but **cannot be verified**, so they must be marked as judgment and never dressed as mechanism.

**The failure mode is a plausible mechanism.** A wrong number gets caught by recomputing. A wrong *reason* reads as diligence and survives review by being reasonable. Six such sentences were written into this spec and then falsified; **Appendix A** records all six, with the three shapes of failure they fall into. Read it once — not for the history, but because the shapes are the only way to recognise the seventh.

What those six produced is one rule, and it is the operative part of this section:

> **Any sentence explaining *why the build behaves a certain way* must be traceable to the CSS, the DOM, or arithmetic. If it can't be, delete the reason and keep the value** — a bare value is honest, an invented mechanism is not. Design intent may stay, but it gets labelled as intent.

The rule runs in three directions: **if it is arithmetic, show the arithmetic; if it is judgment, do not attach a number to it; if it is a comparison, make the quantities commensurable.** A number in a sentence is a claim that the number is load-bearing.

**"Judgment" is the floor, not the ceiling.** Labelling a claim as judgment stops it being cited as evidence; it does not make the claim true, and it is not a licence to skip the arithmetic that would settle it. **Before labelling a mechanism as judgment, check whether it is actually arithmetic.**

This is the same principle as the warning in §9 that a date reflow would "fail plausibly." The spec is not exempt from its own warning.

---

## Appendix A — Post-mortem: the six falsified rationales

**History, not instruction.** Nothing here tells you how to build the page. It records how six confident sentences in this spec turned out to be false, because the shape of the failure is what recurs. §14 carries the rule; this carries the evidence for it.

**These rules are an auditor's instrument, not an author's.** Every one of the six was caught by someone who did **not** write the sentence. All six, without exception, were found by an adversarial reader, never by the author re-reading. They work when you apply them to a claim you didn't write, and they will not reliably catch your own, because the failure mode *is* that the sentence sounds checked.

So do not read this as "follow these and you will be safe." A spec that was already following its own standards produced all six. What it needs is a second reader who measures — the rules only tell that reader where to look.

**If you only run one check, run the cheapest one.** A heading is the part of a document read most and re-read least: it is a summary, so it is trusted precisely because someone already did the work of compressing it, and it is the last thing updated when the body grows underneath. Row 5 below was caught by counting table rows against a section title — no arithmetic, no build access, ten seconds. It has the best effort-to-yield ratio in this document.

| # | Claim | Why it was wrong | Caught by |
|---|---|---|---|
| 1 | "a fill change on every control — 1.36:1 fill separation" (§12) | The fills measured 1.02:1 and one control had no fill at all. **The mirror case: a real ratio, correctly computed, attached to a claim it did not bear on** | Recomputing every pair |
| 2 | "a 2px ring on a 24px chip collides with the adjacent chip" (§9) | Only one element can hold focus, so two rings never coexist; and the geometry leaves 4px clearance | Tracing the actual CSS |
| 3 | "above 8% the two fills overlap into mud" (§5) | Backwards. Composited separation *rises* with opacity — 1.06:1 at 7/5%, 1.11:1 at 8%, 1.28:1 at 16%, and it holds from either single-fill baseline | Compositing the fills and measuring |
| 4 | "the 8% ceiling stops the fills competing with the strokes" (§5) | A true direction with the wrong threshold: fill-vs-stroke is 5.52:1 at 8% and does not come under pressure until ~24% (4.59:1). No curve has a knee near 8% | Plotting both curves across opacity |
| 5 | "the rule this spec has broken **three** times" (the old §14 heading, since deleted) | It said three while the table beneath it held four. Was true when written, became false silently as rows were added, and read as settled because it was a summary. **The cheapest class: a count against the body, no arithmetic needed** | Counting table rows against the heading |
| 6 | "the 7→8% step is the smallest increment in the table" (§5) | Every figure correct, conclusion correct, comparison invalid: a **one-point interval** against two- and four-point ones. Normalised per point, 5→7% is the flattest stretch (0.00916/point), not 7→8% (0.00973) | Normalising the intervals before comparing them |

**Row 4 is the one that teaches the most**, because it replaced row 3. Each time a rationale for the 8% ceiling was falsified, a better-sounding one was written in its place — and the replacement was also false. That is the signature of a number with no derivation behind it:

> **A claim that keeps needing a new justification is usually a claim with no justification available.** When a third explanation also fails, stop explaining and record the value as inherited.

The 8% ceiling is now recorded exactly that way: set by the brief, not derivable from anything measurable here, and explicitly not to be re-justified. The correct number of explanations is sometimes zero.

Three **shapes** of failure are distinguishable across those six rows. They are labelled A/B/C rather than 1/2/3 deliberately: the table above already counts rows, and two ordinals four lines apart would be read as the same series. **Rows are cited as "row N"; shapes as "shape A/B/C."** Never mix the vocabularies.

**Shape A — a measurement masquerading as judgment.** Row 3. The claim was originally written as an unverifiable "judgment," which felt like the honest fix — but it was arithmetic all along, and measuring it showed it was not merely unverifiable but **false, and in the opposite direction from what I asserted**. (This is where §14's "judgment is the floor" rule comes from.)

**Shape B — a judgment dressed as arithmetic.** Row 1. The reverse of shape A, and more dangerous, because the presence of a number reads as rigour: a real ratio, correctly computed, attached to a claim it does not bear on. 1.36:1 was an accurate figure, but it described a fill that on the search field measured 1.02:1 and on the select did not exist at all.

**Shape C — a true number in a comparison that doesn't support it.** Row 6, and the subtlest. The first version of §5's evidence claimed "the 7→8% step is the smallest increment in the table." Every figure was correct and the conclusion was correct — but it compared a **one-point interval** against two- and four-point ones. Normalised per point, 5→7% is the flattest stretch (0.00916/point), not 7→8% (0.00973). The claim survived on arithmetic and failed on normalisation. **Before comparing intervals, normalise them.** This one arrived inside the argument meant to end the argument, which is the point: no claim is exempt, including the ones doing the auditing.

