# Publish the Bokki Editor pages (for the ChatGPT/Codex site project)

bokkiyaw.com is served from the ChatGPT-hosted site project "bokkiyaw-company" (the Cloudflare account only holds DNS and email routing), so the pages have to be published from there. Give this to the Codex/ChatGPT session that deploys the site:

> Add three static pages to the bokkiyaw.com site, taken as they are from the folder `docs/site/` of the repository `BOKKI Editor`:
> `support/editor/index.html`, `privacy/editor/index.html`, `products/editor/index.html`.
> Then, matching how Bokki Encoder is listed everywhere:
> 1. add "Bokki Editor" (`/products/editor/`) to the PRODUCTS menu in the header of every page and to the products section of the home page;
> 2. add it to the policy switcher on every privacy page and to the privacy index `/privacy/`;
> 3. add the three new URLs to `sitemap.xml`;
> 4. keep every existing page and asset unchanged otherwise. Deploy to the custom domain and check that `https://bokkiyaw.com/support/editor/`, `/privacy/editor/` and `/products/editor/` return 200.

The text of the three pages is final for App Store review (support e-mail support@bokkiyaw.com; "no data collected" privacy policy; 7-day trial then one purchase). The product page has no screenshots yet; they can be added later.

## Open-source notice page, and the stable URL the licence needs (2026-10-24)

BOKKI Editor decodes AVI/WMV/MKV through FFmpeg, statically linked, so LGPL 2.1 §6 applies: every
release has to offer the complete corresponding source **and** the means to relink it. That offer
needs a URL that survives between releases, and the decision is that it lives on bokkiyaw.com.

Add a fourth page plus a folder that can hold release files:

- `products/editor/opensource/index.html` → `https://bokkiyaw.com/products/editor/opensource/`
  What is bundled (FFmpeg 8.1.1, LGPL 2.1, statically linked), the licence texts (the same ones the
  app shows under Settings → About, in `App/Sources/OpenSource/`), the written offer, and a list of
  releases with their files.
- Files, one pair per release, **never deleted and never renamed**:
  - `…/opensource/BOKKIEditor-<version>-<build>-Source.tar.xz` — FFmpeg's corresponding source plus
    the exact build configuration
  - `…/opensource/BOKKIEditor-<version>-<build>-RelinkMaterials.tar.xz` — the app's object files and
    the link command, so the FFmpeg part can be replaced and relinked
- Link the page from `/products/editor/` and `/support/editor/`, and add the page to `sitemap.xml`.

The files are produced from `Vendor/OpenSourceCompliance/bokki/` in the app repository once a build
is final, so the page can go up first with the offer text and the links appear when the files land.
For the first release (1.0, build 75) they are already built and waiting in `build/opensource/`:

| File | Size | SHA-256 |
|---|---|---|
| `BOKKIEditor-1.0-75-Source.tar.xz` | 11.7 MB | `8ebacb1d9dcf88b0e9dcd8703a8a20915932d619ed9a3ba72fcca1e7a7bb3d6b` |
| `BOKKIEditor-1.0-75-RelinkMaterials.tar.xz` | 4.0 MB | `a72759057aac90927dc3b5aeb1854b4b85eb1aff6dd6028cceadd318c436cb65` |

The relinking approach is settled: **object files plus the link command**, not a dynamic framework,
so both halves go up together. List the SHA-256 next to each download on the page — that is how a
reader can tell the file they got is the one this release was built from. Do not change these URLs
afterwards: a dead offer link is the same as no offer.
