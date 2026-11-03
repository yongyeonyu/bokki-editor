# bokkiyaw.com pages for Bokki Editor

The site's source is `~/Documents/bokkiyaw-site` (Cloudflare Pages project `bokkiyaw`, direct upload). Read its README first. Every upload replaces the whole site, so deploy only from there. The pages live at:

- `site/products/editor/index.html`            -> https://bokkiyaw.com/products/editor/
- `site/support/editor/index.html`             -> https://bokkiyaw.com/support/editor/
- `site/privacy/editor/index.html`             -> https://bokkiyaw.com/privacy/editor/
- `site/products/editor/opensource/index.html` -> https://bokkiyaw.com/products/editor/opensource/
- `site/assets/editor/`                        -> the icon and screenshots

The files in this folder are copies for reading alongside the app code. Edit the site repository, then copy back here.

The LGPL pair for each distributed build is **not** published (owner's decision, 2026-11-03: the relink materials carry a local path). The open-source page makes a written offer and lists the SHA-256 values; requests go to support@bokkiyaw.com. Keep each pair from `build/opensource/` somewhere safe for as long as the offer runs. `build/` is not committed and not backed up by this repository.

`bash scripts/deploy.sh` in the site repository uploads a preview. `--production` is run only by the main session, after the owner approves. The shared home page, header, menu, `sitemap.xml` and privacy index belong to the main session too.
