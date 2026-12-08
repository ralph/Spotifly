// The Spotifly website (plans/open/product-website.md). Static output; .github/workflows/website.yml builds it
// and publishes dist/ to the gh-pages branch.
import { defineConfig } from 'astro/config';
import tailwindcss from '@tailwindcss/vite';

export default defineConfig({
  site: 'https://spotifly.saltybytes.de',
  trailingSlash: 'always',
  build: { format: 'directory' },
  devToolbar: { enabled: false },
  vite: {
    plugins: [tailwindcss()],
    // The screenshots and covers live in the repository's images/ and demo/, outside this folder.
    server: { fs: { allow: ['..'] } },
  },
});
