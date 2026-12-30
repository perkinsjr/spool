// Put the visitor's desktop platform first, keeping every download available.
if ((navigator.userAgentData?.platform || navigator.platform).startsWith('Win')) {
  const windows = document.querySelector('.windows');
  const mac = document.querySelector('.mac');
  mac.before(windows);
  mac.classList.remove('primary');
  mac.querySelector('span').textContent = 'Mac';
  windows.querySelector('summary').classList.add('primary');
  windows.querySelector('span').textContent = 'Download for Windows';
}

// The disclosure menus and screenshot links also work when JavaScript is off.
const popovers = document.querySelectorAll('.popover');
for (const menu of popovers) {
  const summary = menu.querySelector('summary');
  document.addEventListener('click', event => {
    if (!menu.contains(event.target) || event.target.closest('a')) menu.open = false;
  });
  document.addEventListener('focusin', event => {
    if (!menu.contains(event.target)) menu.open = false;
  });
  menu.addEventListener('keydown', event => {
    if (event.key === 'Escape' && menu.open) {
      menu.open = false;
      summary.focus();
    }
  });
}

const screenLink = document.querySelector('#screen');
const capture = document.querySelector('#capture');
const caption = document.querySelector('#caption');
const choices = Array.from(document.querySelectorAll('.switcher a'));
const viewer = document.querySelector('.viewer');
const viewport = viewer.querySelector('.viewer-body');
const enlarged = viewer.querySelector('img');
const zoomButton = viewer.querySelector('.magnify');
choices[0].dataset.srcset = capture.srcset;
let requested = choices[0];

async function show(choice) {
  requested = choice;
  const next = new Image();
  next.sizes = capture.sizes;
  next.srcset = choice.dataset.srcset;
  next.src = choice.href;
  screenLink.setAttribute('aria-busy', 'true');
  try {
    await next.decode();
  } catch {
    if (requested === choice) {
      screenLink.removeAttribute('aria-busy');
      caption.textContent = 'Couldn’t load the screenshot. Select it again to retry.';
    }
    return;
  }
  if (requested !== choice) return;

  for (const link of choices) link.removeAttribute('aria-current');
  choice.setAttribute('aria-current', 'true');
  capture.srcset = next.srcset;
  capture.src = choice.href;
  screenLink.href = choice.href;
  capture.alt = choice.dataset.alt;
  screenLink.setAttribute('aria-label', 'Enlarge the ' + choice.textContent.trim() + ' screenshot');
  caption.textContent = choice.dataset.caption;
  screenLink.removeAttribute('aria-busy');
  if (viewer.open) updateViewer();
}

function unmodified(event) {
  return !event.metaKey && !event.ctrlKey && !event.altKey && !event.shiftKey;
}

for (const link of choices) {
  link.addEventListener('click', event => {
    if (!unmodified(event)) return;
    event.preventDefault();
    show(link);
  });
}

function adjacent(direction) {
  return choices[(choices.indexOf(requested) + direction + choices.length) % choices.length];
}

function step(event) {
  if (event.key !== 'ArrowRight' && event.key !== 'ArrowLeft') return;
  if (viewer.open && viewport.classList.contains('zoom')) return;
  event.preventDefault();
  const direction = event.key === 'ArrowRight' ? 1 : -1;
  const next = adjacent(direction);
  if (!viewer.open) next.focus({ preventScroll: true });
  show(next);
}

// Short taps enlarge the shot. A horizontal swipe changes the selected screen.
let touch;
screenLink.addEventListener('touchstart', event => {
  touch = event.touches.length === 1 ? event.touches[0] : null;
}, { passive: true });
// Claim a horizontal gesture before the browser treats it as a fling and
// swallows a subsequent tap. Leave vertical scroll and pinch zoom alone.
screenLink.addEventListener('touchmove', event => {
  if (!touch || !event.cancelable) return;
  const dx = event.touches[0].clientX - touch.clientX;
  const dy = event.touches[0].clientY - touch.clientY;
  if (Math.abs(dx) > 10 && Math.abs(dx) > 2 * Math.abs(dy)) event.preventDefault();
}, { passive: false });
screenLink.addEventListener('touchend', event => {
  if (!touch) return;
  const dx = event.changedTouches[0].clientX - touch.clientX;
  const dy = event.changedTouches[0].clientY - touch.clientY;
  touch = null;
  if (Math.abs(dx) < 45 || Math.abs(dx) < 2 * Math.abs(dy)) return;
  if (event.cancelable) event.preventDefault();
  show(adjacent(dx < 0 ? 1 : -1));
});

function updateViewer() {
  const selected = choices.find(link => link.hasAttribute('aria-current'));
  viewer.querySelector('.viewer-controls span').textContent = selected.textContent.trim();
  enlarged.src = capture.src;
  enlarged.alt = capture.alt;
  viewport.classList.remove('zoom');
  zoomButton.setAttribute('aria-pressed', 'false');
  viewport.scrollTo(0, 0);
}

function toggleZoom(x, y) {
  const zoomed = viewport.classList.toggle('zoom');
  zoomButton.setAttribute('aria-pressed', String(zoomed));
  if (zoomed) {
    viewport.scrollTo(x * enlarged.clientWidth - viewport.clientWidth / 2,
      y * enlarged.clientHeight - viewport.clientHeight / 2);
    viewport.focus({ preventScroll: true });
  }
}

document.querySelector('.switcher').addEventListener('keydown', step);
screenLink.addEventListener('click', event => {
  if (!unmodified(event) || !viewer.showModal) return;
  event.preventDefault();
  updateViewer();
  viewer.showModal();
});
viewer.addEventListener('keydown', step);
viewer.querySelector('.prev').addEventListener('click', () => show(adjacent(-1)));
viewer.querySelector('.next-shot').addEventListener('click', () => show(adjacent(1)));
viewer.querySelector('.close').addEventListener('click', () => viewer.close());
zoomButton.addEventListener('click', () => toggleZoom(.5, .5));
enlarged.addEventListener('click', event => {
  toggleZoom(event.offsetX / enlarged.clientWidth, event.offsetY / enlarged.clientHeight);
});
viewer.addEventListener('click', event => {
  if (event.target === viewer) viewer.close();
});
