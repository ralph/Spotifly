# A product website that makes people want Spotifly

Status: **Done**, 2026-12-08, branch `feature/website`. The animations' timing was checked in the Browser pane
with GSAP's lag smoothing off, since the pane draws only about two frames a second.
Components: `website/`, `.github/workflows/website.yml`, the `gh-pages` branch, `README.md`
Found: 2026-12-08, while rewriting the README: the site worked, but it was not beautiful

## Summary

`website/` is a new one-page site at https://spotifly.saltybytes.de, built with Astro, Tailwind CSS and GSAP. It
replaces the hand-written page on `ralph.github.io/Spotifly`. It shows the app in screenshots from the demo mode,
and asks visitors to download and to star the repository.

## Problem

The old site was one plain page. It did not show what the app looks like or why someone would want it, and it
gave no reason to download or star the project.

## Solution

Ralph approved a design on a canvas first ("Spotifly website design": a landing page and a motion storyboard).

### Decisions

1. **The stack is FibreTuner's** (`~/code/dvbi/website`): Astro 7, static; Tailwind CSS 4 through its Vite
   plugin, with tokens in `global.css`; Bricolage Grotesque and Inter, served by the site; GSAP 3 with
   ScrollTrigger and MotionPath in `motion.ts`. The site loads nothing from other servers.
2. **The address is `spotifly.saltybytes.de`**, like `fibretuner.saltybytes.de`. The DNS record (a CNAME to
   `ralph.github.io`) already existed; `public/CNAME` tells Pages. GitHub redirects the old address.
3. **English only.** The app speaks three languages; the site does not need to.
4. **The look is the icon's:** a night in ink-teal, the icon's mint as the main accent, sun yellow and coral for
   highlights, and the icon's paper plane as the mascot.
5. **The pictures are not copied.** The page imports the screenshots from `images/screenshots/` and the covers
   from `demo/covers/`, and Astro resizes them at build time. So retaking the README's screenshots updates the
   site too.
6. **The version comes from `CHANGELOG.md`** at build time, so the hero does not go stale after a release. The
   workflow runs for changes to the changelog, `images/` and `demo/covers/` for that reason.
7. **The texts follow the README**; `src/data/site.ts` holds the FAQ and the shortcuts.

### The page

A header with a "Star on GitHub" button; the hero (headline, Download for Mac, the `brew` line with a copy
button, the Now Playing screenshot among floating covers); a row of the invented covers, with a note that they
are invented; "Why Spotifly" as seven tiles; Playing On; a gallery with six tabs; the miniplayer; the shortcuts
as keys; three setup steps; the FAQ; and a green band that asks for a star.

### Motion

Every element is in its end state in the HTML; `motion.ts` only moves it there, as on FibreTuner.

- **Without JavaScript or with Reduce Motion**, the page shows the end state. A `js-intro` class hides the
  hero's headline until the script has set its start; it removes itself after 3 s if the script never runs.
- **Hero:** the plane flies in along the dotted trail, which draws itself through a mask, and four notes pop out
  of it. The headline rises in. Then the notes bob, and every ten seconds the plane loops the loop. The plane
  turns around its nose (`transformOrigin` 86 px 26 px into its box, with `smoothOrigin` off, or GSAP shifts it).
- **Scrolling:** the app's window lies flat as it comes up, and the covers around it drift.
- **Loops while in view:** the covers slide sideways (hover slows them to a stop), "Playing" hops from device to
  device, ⌘ and L press themselves, the light and dark swatches trade places, the sound bars bounce, and rings
  pulse from the device that plays in the Playing On screenshot.
- **Once:** the tiles and steps rise in, the slab behind Playing On swings in, and the star spins and bursts.
- **The gallery** is a grid of six screenshots without JavaScript, and ARIA tabs with it (arrow keys, Home,
  End). The green pill slides to the chosen tab.
- **"Stop the animations"** under the hero ends everything for the visit; turning on Reduce Motion does the same.

### Publishing

`.github/workflows/website.yml` builds every PR that touches the site. On main, it replaces everything on
`gh-pages` with the build and asks Pages to rebuild, since a push made with `GITHUB_TOKEN` starts no build.
`gh-pages` held only the old `index.html`.

## Verification

- `npm run build` builds the page; Astro resizes 53 pictures.
- Browser pane at 1440 × 900 and 375 × 812, the page stopped in its end state: every section in place, no
  sideways scrolling on the phone.
- Headless Chrome with `--force-prefers-reduced-motion` shows the complete page: `public/og.png` is that capture.
- The take-off, timed in the pane with lag smoothing off: the plane ends at its drawn place (1290, 40, −13°),
  both headline lines are visible, the trail is drawn, and `js-intro` is gone. Its loop-the-loop returns it to
  the same place.
- The loops, sampled in the pane: the shelf moves, "Playing" goes 0 → 1 → 2 → 0, the swatches trade places,
  the rings pulse, and every tile ends fully visible.
- The gallery: a click shows only its screenshot, the arrow keys move and wrap, and the pill follows.
- "Stop the animations" puts the plane back exactly and resets the devices.
- Not checked: the workflow's first run and the domain going live, which happen after the merge.
