# bokkiyaw.com pages for Bokki Editor

Upload these four pages to the site root, next to the Encoder ones:

- `support/editor/index.html`             -> https://bokkiyaw.com/support/editor/
- `privacy/editor/index.html`             -> https://bokkiyaw.com/privacy/editor/
- `products/editor/index.html`            -> https://bokkiyaw.com/products/editor/
- `products/editor/opensource/index.html` -> https://bokkiyaw.com/products/editor/opensource/

They use the site's own `/style.css`, `/family.css` and `/app.js`, and the same header/footer as the Encoder pages. Also add a "Bokki Editor" entry to the products list on the home page and to the privacy index (`/privacy/`) and the policy switcher of the other privacy pages.

The open-source page also needs the release files, uploaded next to it (not in the repository — they are build output):

- `products/editor/opensource/BOKKIEditor-1.0-76-Source.tar.xz` (11.7 MB)
- `products/editor/opensource/BOKKIEditor-1.0-76-RelinkMaterials.tar.xz` (4.2 MB)

They come from `build/opensource/` in the app repository, and the page already lists their SHA-256 values. Never rename or delete a published pair: the LGPL offer has to stay reachable for as long as the build is distributed.
