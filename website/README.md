# The Spotifly website

https://spotifly.saltybytes.de, built with Astro, Tailwind CSS and GSAP. The plan is
`../plans/done/product-website.md`.

```bash
npm install
npm run dev      # http://localhost:4321
npm run build    # into dist/
```

- `src/pages/index.astro` is the page; its texts and links are in `src/data/site.ts`, which keeps them in step
  with the README. The version in the hero comes from `../CHANGELOG.md` at build time.
- The screenshots are the repository's `images/screenshots/`, and the covers `demo/covers/`. Both come from the
  app's demo mode (DEVELOPMENT.md → Screenshots); Astro resizes them at build time.
- `src/scripts/motion.ts` has every animation. The HTML is drawn in the end state, and the script only moves
  things there: without JavaScript, or with Reduce Motion, the page is complete and still.
- `public/llms.txt` says the same about the command-line tool as the README's "Command line", for agents that
  look up the site. Change both together.
- `public/og.png` is the link preview. To redo it, run the dev server and:
  `"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --hide-scrollbars --force-prefers-reduced-motion --window-size=1280,640 --screenshot=public/og.png http://localhost:4321/`

`.github/workflows/website.yml` builds every PR that touches the site, and publishes main to the `gh-pages`
branch, which GitHub Pages serves. `public/CNAME` holds the domain.
