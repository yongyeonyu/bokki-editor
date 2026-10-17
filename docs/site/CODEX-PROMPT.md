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
