# Publish the Bokki Editor pages (for the ChatGPT/Codex site project)

bokkiyaw.com is served from the ChatGPT-hosted site project "bokkiyaw-company" (the Cloudflare account only holds DNS and email routing), so the pages have to be published from there. Give this to the Codex/ChatGPT session that deploys the site:

> Add four static pages to the bokkiyaw.com site, taken as they are from the folder `docs/site/` of the repository `BOKKI Editor`:
> `support/editor/index.html`, `privacy/editor/index.html`, `products/editor/index.html`,
> `products/editor/opensource/index.html`.
> Then, matching how Bokki Encoder is listed everywhere:
> 1. add "Bokki Editor" (`/products/editor/`) to the PRODUCTS menu in the header of every page and to the products section of the home page;
> 2. add it to the policy switcher on every privacy page and to the privacy index `/privacy/`;
> 3. add the four new URLs to `sitemap.xml`;
> 4. keep every existing page and asset unchanged otherwise. Deploy to the custom domain and check that `https://bokkiyaw.com/support/editor/`, `/privacy/editor/`, `/products/editor/` and `/products/editor/opensource/` return 200.

The text of the four pages is final for App Store review (support e-mail support@bokkiyaw.com; "no data collected" privacy policy; 7-day trial then one purchase). The product page has no screenshots yet; they can be added later.

## Open-source notice page, and the stable URL the licence needs (2026-10-24)

BOKKI Editor decodes AVI/WMV/MKV through FFmpeg, statically linked, so LGPL 2.1 §6 applies: every release has to offer the complete corresponding source **and** the means to relink it. That offer needs a URL that survives between releases, and the decision is that it lives on bokkiyaw.com at `https://bokkiyaw.com/products/editor/opensource/`.

The page itself is written and sits at `docs/site/products/editor/opensource/index.html`. What it cannot carry is the files — they are build output:

- `…/opensource/BOKKIEditor-<version>-<build>-Source.tar.xz` — FFmpeg's corresponding source plus the exact build configuration
- `…/opensource/BOKKIEditor-<version>-<build>-RelinkMaterials.tar.xz` — the app's object files and the link command, so the FFmpeg part can be replaced and relinked

Both go in the same folder as the page, one pair per release, **never deleted and never renamed**. The page already prints the SHA-256 next to each download, so a reader can tell that the file they got is the one this release was built from.

For the first release (1.0, build 76) the pair is built and waiting in `build/opensource/`:

| File | Size | SHA-256 |
|---|---|---|
| `BOKKIEditor-1.0-76-Source.tar.xz` | 11.7 MB | `ce94961356393ff7c901304a8b1c43378395e43aaf8b2df440dc7462b9bb315d` |
| `BOKKIEditor-1.0-76-RelinkMaterials.tar.xz` | 4.2 MB | `7d96938936af5e19f4b590f8b05637ecf8fc4a8a7d1c0283191b00bfc2effae6` |

The relinking approach is settled: **object files plus the link command**, not a dynamic framework, so both halves go up together. Do not change these URLs afterwards: a dead offer link is the same as no offer.
