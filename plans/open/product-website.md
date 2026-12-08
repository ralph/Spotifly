# A product website that makes people want Spotifly

Status: **Open**, not planned yet. Starts once the new README is merged.
Components: the `gh-pages` branch (today's site at https://ralph.github.io/Spotifly/), `demo/`
Found: 2026-12-08, while rewriting the README: the site works, but it is not beautiful

## Summary

Replace today's site with a product page in the style of a modern Mac app's site: a strong
hero, screenshots of the app in demo mode, and playful animations.

## Problem

The site is plain. It does not show what the app looks like or why someone would want it,
and it gives no reason to download or star the project.

## Solution

Not designed yet. The stack Ralph wants, as on his FibreTuner site:

- **Builder:** Astro 7, a purely static site, configured in `astro.config.mjs`. A GitHub
  workflow builds it and publishes it through the `gh-pages` branch.
- **CSS:** Tailwind CSS 4 through its Vite plugin, plus own styles in `global.css`. The fonts
  Bricolage Grotesque and Inter are served by the site itself, not by Google Fonts.
- **Animation:** GSAP 3 with ScrollTrigger in `motion.ts`, animating own SVG illustrations on
  the start page. Endless animations run only while they are in view. With "Reduce motion" on,
  nothing plays, and the page is complete without JavaScript, because every element is in its
  final state in the HTML.

Screenshots come from the Debug build's demo mode (`SPOTIFLY_DEBUG_DEMO`, see
`Spotifly/Store/DemoLibrary.swift`), the same invented library as the README's, and the site
can show more of them than the README does. The README's copy (the tagline, the "why"
blocks, the FAQ) is the starting point for the site's text.

## Verification

Not planned yet.
