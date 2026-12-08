// The landing page's animations (plans/open/product-website.md, Motion). Every element is in its end state in the
// HTML; this script only moves it there. With "reduce motion" on, it does nothing. Loops play only while their
// section is on screen, and the "Stop the animations" button under the hero ends everything for the visit.
import { gsap } from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';
import { MotionPathPlugin } from 'gsap/MotionPathPlugin';

const $ = <T extends Element = SVGElement>(selector: string) => document.querySelector<T>(selector)!;
const all = <T extends Element = HTMLElement>(selector: string) => gsap.utils.toArray<T>(selector);

/** Plays loops only while `trigger` is on screen. */
const whileVisible = (trigger: string | Element, ...loops: gsap.core.Animation[]) =>
  ScrollTrigger.create({
    trigger,
    start: 'top bottom',
    end: 'bottom top',
    onToggle: (self) => loops.forEach((loop) => (self.isActive ? loop.play() : loop.pause())),
  });

/** The plane's resting place, as drawn in PaperPlane.astro. Its nose is at its own 0 0, which is 86 and 26 px
 *  into its bounding box, the box GSAP turns SVG elements in: so it turns around the nose. */
const PLANE = { x: 1290, y: 40, rotation: -13 };
const NOSE = '86px 26px';

function hero() {
  const root = document.documentElement;
  const fresh = root.classList.contains('js-intro');
  const reveal = $<SVGPathElement>('#trail-reveal');
  const length = reveal.getTotalLength();
  const notes = all<SVGGElement>('.note');
  // smoothOrigin would shift the plane to keep it still as the origin moves; it should stay where it is drawn.
  gsap.set('#plane', { transformOrigin: NOSE, smoothOrigin: false });

  // 1. Take-off: the plane flies in along the trail, which draws itself behind it, and notes pop out of the trail.
  //    Then the headline rises in, and "Mac app." lights up last. If this script came so late that the head's
  //    fallback already showed the page, it stays as it is.
  const flight = 1.6;
  const intro = gsap.timeline({ delay: 0.3, paused: !fresh });
  intro
    .fromTo(reveal, { strokeDasharray: length, strokeDashoffset: length }, { strokeDashoffset: 0, duration: flight, ease: 'power1.inOut' }, 0)
    .to('#plane', { motionPath: { path: '#trail', autoRotate: true }, duration: flight, ease: 'power1.inOut' }, 0)
    .to('#plane', { rotation: PLANE.rotation, duration: 0.3, ease: 'power2.out' })
    .from('.hero .line', { yPercent: 50, opacity: 0, duration: 0.7, stagger: 0.12, ease: 'power3.out' }, 0.5)
    .from('.hero .mac', { color: '#F4FBF7', duration: 0.5 }, '>-0.1')
    .to('#nav-star', { scale: 1.6, rotation: 72, transformOrigin: '50% 50%', duration: 0.25, yoyo: true, repeat: 1, ease: 'power2.out' }, '<');
  [0.1, 0.27, 0.5, 0.78].forEach((at, i) =>
    intro.from(notes[i], { scale: 0, transformOrigin: '50% 50%', duration: 0.45, ease: 'back.out(3)' }, at * flight + 0.15),
  );
  if (fresh) {
    intro.progress(1).progress(0);
    root.classList.remove('js-intro');
  }

  // 2. The notes bob, each to its own slow rhythm, and every ten seconds or so the plane loops the loop.
  const bob = gsap.timeline({ paused: true });
  notes.forEach((note, i) =>
    bob.to(note, { y: i % 2 ? 5 : -5, duration: 1.6 + i * 0.35, yoyo: true, repeat: -1, ease: 'sine.inOut' }, 0),
  );
  const loop = gsap
    .timeline({ paused: true, repeat: -1, repeatDelay: 9, delay: 4 })
    .to('#plane', {
      motionPath: {
        path: [
          { x: PLANE.x, y: PLANE.y },
          { x: PLANE.x + 55, y: PLANE.y - 30 },
          { x: PLANE.x + 20, y: PLANE.y - 65 },
          { x: PLANE.x - 15, y: PLANE.y - 30 },
          { x: PLANE.x, y: PLANE.y },
        ],
        curviness: 1.4,
        autoRotate: true,
      },
      duration: 1.6,
      ease: 'power1.inOut',
    })
    .to('#plane', { rotation: PLANE.rotation, duration: 0.4, ease: 'power2.out' });

  const start = () => whileVisible('.hero', bob, loop);
  if (fresh) intro.eventCallback('onComplete', start);
  else start();

  // 3. The app's window lies flat as it scrolls up, and the covers around it drift at their own speeds.
  gsap.fromTo(
    '.window',
    { rotationX: 22, scale: 0.94, transformOrigin: '50% 100%' },
    { rotationX: 0, scale: 1, ease: 'none', scrollTrigger: { trigger: '.window-wrap', start: 'top 95%', end: 'top 20%', scrub: true } },
  );
  all('.float-cover').forEach((cover) =>
    gsap.to(cover, {
      y: Number(cover.dataset.speed),
      ease: 'none',
      scrollTrigger: { trigger: '.window-wrap', start: 'top bottom', end: 'bottom top', scrub: true },
    }),
  );
}

function shelf() {
  // The covers slide sideways in an endless row: the track holds the row twice and moves by one row. Hovering
  // slows it to a stop.
  const covers = all('.shelf-set:first-child .shelf-cover').length;
  const slide = gsap.to('.shelf-track', { xPercent: -50, duration: covers * 2, ease: 'none', repeat: -1, paused: true });
  whileVisible('.shelf', slide);
  const window = $<HTMLElement>('.shelf-window');
  window.addEventListener('mouseenter', () => gsap.to(slide, { timeScale: 0, duration: 0.6 }));
  window.addEventListener('mouseleave', () => gsap.to(slide, { timeScale: 1, duration: 0.6 }));
}

/** The Connect tile's rows. The one that plays says so; the others name their kind, from data-label. */
const devices = () => all('.device');
const show = (row: HTMLElement, playing: boolean) => {
  row.classList.toggle('active', playing);
  row.querySelector('.state')!.textContent = playing ? 'Playing' : row.dataset.label!;
};

function tiles() {
  // The tiles rise in, then each acts out its feature.
  gsap.from('.tiles .tile', { y: 30, opacity: 0, duration: 0.6, stagger: 0.08, ease: 'power2.out', scrollTrigger: { trigger: '.tiles', start: 'top 85%' } });

  // "Playing" hops from device to device.
  const rows = devices();
  let active = 0;
  const hop = () => {
    show(rows[active], false);
    active = (active + 1) % rows.length;
    show(rows[active], true);
    gsap.fromTo(rows[active], { scale: 0.96 }, { scale: 1, duration: 0.4, ease: 'back.out(3)' });
  };
  const hops = gsap.timeline({ paused: true, repeat: -1 }).call(hop, undefined, 2.4);

  // ⌘ and L press themselves.
  const [command, l] = all('.key');
  const keys = gsap
    .timeline({ paused: true, repeat: -1, repeatDelay: 3 })
    .call(() => command.classList.add('pressed'), undefined, 0.5)
    .call(() => l.classList.add('pressed'), undefined, 0.7)
    .call(() => [command, l].forEach((key) => key.classList.remove('pressed')), undefined, 1);

  // The light and dark swatches trade places, and back.
  const [light, dark] = all('.swatch');
  const distance = () => dark.offsetLeft - light.offsetLeft;
  const swap = gsap
    .timeline({ paused: true, repeat: -1, repeatDelay: 2.5, yoyo: true })
    .to(light, { x: distance, duration: 0.7, ease: 'power2.inOut' }, 0)
    .to(dark, { x: () => -distance(), duration: 0.7, ease: 'power2.inOut' }, 0);

  // The sound bars bounce.
  const bars = gsap.to('.bar', {
    scaleY: 0.45,
    transformOrigin: '50% 50%',
    duration: 0.55,
    ease: 'sine.inOut',
    stagger: { each: 0.12, yoyo: true, repeat: -1 },
    paused: true,
  });

  whileVisible('.tiles', hops, keys, swap, bars);
}

function playingOn() {
  // The teal slab swings in behind the screenshot; rings pulse from the device that plays.
  gsap.from('.slab', { rotation: 3, scale: 0.9, opacity: 0, duration: 0.9, ease: 'back.out(1.6)', scrollTrigger: { trigger: '.playing-on', start: 'top 80%' } });
  const rings = gsap
    .timeline({ paused: true, repeat: -1, repeatDelay: 2.5 })
    .fromTo('.ring', { scale: 0.6, opacity: 0.9 }, { scale: 2.6, opacity: 0, duration: 1.6, stagger: 0.45, ease: 'power1.out' });
  whileVisible('.playing-on', rings);
}

function steps() {
  gsap.from('.steps .tile', { y: 30, opacity: 0, duration: 0.6, stagger: 0.12, ease: 'power2.out', scrollTrigger: { trigger: '.steps', start: 'top 85%' } });
}

function star() {
  // The star spins in once and bursts into sparks; the GitHub button wiggles when the pointer comes.
  gsap
    .timeline({ scrollTrigger: { trigger: '.star-band', start: 'top 75%' } })
    .from('#big-star .star', { rotation: -360, scale: 0.4, transformOrigin: '50% 50%', duration: 1, ease: 'back.out(1.7)' })
    .fromTo('#big-star .sparks', { opacity: 0, scale: 0.6, transformOrigin: '50% 50%' }, { opacity: 1, scale: 1.15, duration: 0.35 }, '-=0.25')
    .to('#big-star .sparks', { opacity: 0, scale: 1.4, duration: 0.5 });
  const button = $<HTMLElement>('.star-btn');
  button.addEventListener('mouseenter', () =>
    gsap.to(button, { keyframes: { rotation: [0, -4, 4, -3, 2, 0] }, duration: 0.5, ease: 'none' }),
  );
}

/**
 * Stops every animation for good and puts each element back in its drawn end state: from the page's "stop" button,
 * or when the visitor turns on "reduce motion" while the page is open.
 */
function stop() {
  ScrollTrigger.killAll();
  gsap.globalTimeline.clear();
  gsap.set(
    ['#trail-reveal', '.note', '.hero .line', '.hero .mac', '#nav-star', '.window', '.float-cover', '.shelf-track', '.tile', '.device', '.swatch', '.bar', '.slab', '.ring', '#big-star .star', '#big-star .sparks', '.star-btn'],
    { clearProps: 'all' },
  );
  // The plane's place is its SVG transform, which clearing wipes: put the drawn one back.
  gsap.set('#plane', { clearProps: 'all' });
  $('#plane').setAttribute('transform', `translate(${PLANE.x} ${PLANE.y}) rotate(${PLANE.rotation})`);
  devices().forEach((row, i) => show(row, i === 0));
  all('.key').forEach((key) => key.classList.remove('pressed'));
  document.documentElement.classList.remove('motion', 'js-intro');
  $<HTMLButtonElement>('#still').hidden = true;
}

const reduce = matchMedia('(prefers-reduced-motion: reduce)');
if (!reduce.matches) {
  gsap.registerPlugin(ScrollTrigger, MotionPathPlugin);
  document.documentElement.classList.add('motion');
  hero();
  shelf();
  tiles();
  playingOn();
  steps();
  star();
  const still = $<HTMLButtonElement>('#still');
  still.hidden = false;
  still.addEventListener('click', stop, { once: true });
  reduce.addEventListener('change', (event) => event.matches && stop(), { once: true });
}
