// The website's texts and links. The README is the source: keep the two saying the same things.
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

export const links = {
  repo: 'https://github.com/ralph/Spotifly',
  download: 'https://github.com/ralph/Spotifly/releases/latest',
  changelog: 'https://github.com/ralph/Spotifly/blob/main/CHANGELOG.md',
  commandLine: 'https://github.com/ralph/Spotifly#command-line',
  license: 'https://github.com/ralph/Spotifly/blob/main/LICENSE',
  homebrew: 'https://brew.sh',
};

export const brew = 'brew install ralph/spotifly/spotifly';

/** The newest released version, from the repository's CHANGELOG.md, so the hero never goes stale. */
export const version = (() => {
  const changelog = readFileSync(resolve(process.cwd(), '../CHANGELOG.md'), 'utf8');
  const match = changelog.match(/^## \[(\d+\.\d+\.\d+)\]/m);
  if (!match) throw new Error('CHANGELOG.md names no released version');
  return match[1];
})();

export const site = {
  title: 'Spotifly – Spotify, but it feels like a Mac app',
  description:
    'A small, fast, native Spotify player for macOS, written in SwiftUI. Free and open source, with Spotify Connect, a miniplayer, keyboard shortcuts and a command-line tool.',
};

export const faq: { q: string; a: string }[] = [
  {
    q: 'Is this an official Spotify app?',
    a: 'No. Spotifly is an independent open-source project and is not affiliated with or endorsed by Spotify. It uses your own Spotify account, and it plays with Spotify’s own player, Soloist.',
  },
  {
    q: 'Do I need Spotify Premium?',
    a: 'Yes. Playing on demand, on this Mac or on your other devices, needs Premium.',
  },
  {
    q: 'Why do I need a key for Soloist?',
    a: 'Soloist is Spotify’s player for third-party apps, and Spotify hands out a key for it on its Soloist dashboard. The key is yours: Spotifly keeps it in your Mac’s keychain. Without a key, Spotifly still works as a remote for your phone, speakers and other Spotify devices.',
  },
  {
    q: 'Can I play on AirPlay speakers?',
    a: 'Yes, when macOS sends its sound there: choose the AirPlay speaker as the Mac’s output in Control Center. Spotify Connect speakers appear in Spotifly’s Playing On list directly.',
  },
  {
    q: 'How do I update?',
    a: 'Run brew upgrade spotifly, or download the latest release again. The changelog says what changed.',
  },
  {
    q: 'Does Spotifly collect any data?',
    a: 'No. There are no analytics and no tracking. Spotifly talks to Spotify, and to nothing else. This website has no cookies and loads nothing from other servers.',
  },
];

/** The terminal in the Command line section: the tool's real output, with an album of the demo library. */
export const terminal: { command: string; output?: string }[] = [
  {
    command: 'spotifly play --album "Afterglow Avenue"',
    output: 'album     Afterglow Avenue – Neon Harbor (2025)  spotify:album:…',
  },
  { command: 'spotifly volume 40' },
  {
    command: 'spotifly status',
    output: 'Playing: Neon Boulevard – Neon Harbor\n0:12 of 3:34, on Spotifly at volume 40\nShuffle off, repeat off',
  },
];

export const shortcuts: { label: string; keys: string[] }[] = [
  { label: 'Play / Pause', keys: ['Space'] },
  { label: 'Search', keys: ['⌘', 'F'] },
  { label: 'Next track', keys: ['⌘', '→'] },
  { label: 'Favorites', keys: ['⌘', '1'] },
  { label: 'Like', keys: ['⌘', 'L'] },
  { label: 'Back / Forward', keys: ['⌘', '[', ']'] },
  { label: 'Volume', keys: ['⌘', '↑', '↓'] },
  { label: 'Miniplayer', keys: ['⌥', '⌘', 'M'] },
];
