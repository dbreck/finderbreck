(() => {
  'use strict';

  const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  /* =======================================================
     1. The stage: one real window you can look around in.
        Each part names a capture and the region of it to show.
        Regions are fractions of the capture: [x, y, width, height].
     ======================================================= */
  const PARTS = {
    window: {
      shot: 'columns',
      rect: [0, 0, 1, 1],
      pad: 0,
      mark: false,
      keepWhole: true,
      title: 'The whole window',
      text: `A real FinderBreck window, captured at full size. Pick a part, or ${window.matchMedia('(pointer: coarse)').matches ? 'tap' : 'click'} the window, for a closer look.`
    },
    favorites: {
      shot: 'columns',
      rect: [0, 0.061, 0.154, 0.4],
      hit: [0, 0.061, 0.154, 0.939],
      title: 'Favorites',
      text: 'Group folders the way you work, not the way the disk is laid out. Give each one its own name, icon and color, then drag them into order.'
    },
    tabs: {
      shot: 'columns',
      rect: [0.1575, 0.064, 0.624, 0.08],
      title: 'Tabs and path bar',
      text: 'Every folder can live in a tab, and a tab set saves a whole row of them. Each step of the path bar is clickable, and <kbd>⇧⌘G</kbd> lets you type a path.'
    },
    columns: {
      shot: 'columns',
      rect: [0.1575, 0.146, 0.624, 0.255],
      hit: [0.1575, 0.146, 0.624, 0.79],
      title: 'Columns',
      text: 'Miller columns with a count on every header. Icon and list views are one key away with <kbd>⌘1</kbd> and <kbd>⌘2</kbd>, and a folder can remember its own view.'
    },
    inspector: {
      shot: 'columns',
      rect: [0.785, 0.064, 0.215, 0.5],
      hit: [0.785, 0.064, 0.215, 0.936],
      title: 'Inspector',
      text: 'Select an image to see its pixel size, aspect ratio, DPI and color profile. The palette comes from the image itself: click a swatch to copy its hex value.'
    },
    panes: {
      shot: 'panes',
      rect: [0.1575, 0.064, 0.8425, 0.46],
      hit: [0.1575, 0.064, 0.8425, 0.9],
      keepWhole: true,
      title: 'Two panes',
      text: 'Split any window into two panes, side by side or stacked. Each pane keeps its own tabs and its own view, and <kbd>⌃`</kbd> moves between them.'
    },
    jump: {
      shot: 'palette',
      rect: [0.278, 0.1445, 0.444, 0.511],
      title: 'Jump To',
      text: 'Press <kbd>⌘K</kbd> and type. Jump To searches favorites, recent folders, open tabs and commands, then opens the result here, in a new tab or in the other pane.'
    },
    terminal: {
      shot: 'palette',
      rect: [0.156, 0.683, 0.625, 0.266],
      title: 'Terminal',
      text: 'A zsh terminal docked under your files. With Follow folder on, it changes directory as you browse, and only while the prompt is idle.'
    },
    quicklook: {
      shot: 'quicklook',
      rect: [0, 0, 1, 1],
      pad: 14,
      mark: false,
      title: 'Quick Look',
      text: 'Press <kbd>Space</kbd> on Markdown, code or plain text. Select and copy what you see, switch between Formatted and Raw, or press Edit to format and save in place.'
    }
  };

  // Scales are CSS pixels per capture pixel; 0.5 is the app at its real size.
  const MAX_SCALE = 0.72;
  const READABLE = 0.4;
  // The camera move takes 500ms (--move in the stylesheet) and covers most of its
  // distance early, so the pink frame can start to fade in at 300ms as it settles.
  const MARK_DELAY = 300;
  // How far the light behind the window leans toward the part in view, as a
  // percentage of the light's own size for a part at the window's very edge.
  const LIGHT_REACH = 8;

  const stage = document.querySelector('[data-stage]');
  if (stage) {
    const frame = stage.querySelector('[data-frame]');
    const lens = stage.querySelector('[data-lens]');
    const mark = stage.querySelector('[data-mark]');
    const glow = stage.querySelector('[data-glow]');
    const tablist = stage.querySelector('[data-parts]');
    const tabs = Array.from(stage.querySelectorAll('[data-part]'));
    const noteTitle = stage.querySelector('[data-note-title]');
    const noteText = stage.querySelector('[data-note-text]');
    const shots = {};
    stage.querySelectorAll('[data-shot]').forEach((img) => { shots[img.dataset.shot] = img; });

    let current = 'window';
    let wide = false; // true while a zoomed part is pulled back to its whole capture
    let activeImg = shots.columns;
    let geometry = null;
    let markTimer = 0;

    const natural = (img) => [Number(img.getAttribute('width')), Number(img.getAttribute('height'))];

    function loadShot(img) {
      if (img.dataset.src) {
        img.src = img.dataset.src;
        delete img.dataset.src;
      }
    }

    // Where a capture sits in the frame so that `rect` is in view.
    function fit(img, rect, pad, keepWhole) {
      const fw = frame.clientWidth;
      const fh = frame.clientHeight;
      const [nw, nh] = natural(img);
      const base = Math.min(fw / nw, fh / nh);
      const region = rect || [0, 0, 1, 1];
      const p = !rect ? 0 : pad === undefined ? Math.min(fw, fh) * 0.07 : pad;
      let scale = base;
      let fromLeft = false;
      let fromTop = false;

      if (rect) {
        const whole = rect[2] === 1 && rect[3] === 1;
        const byWidth = (fw - 2 * p) / (rect[2] * nw);
        const byHeight = (fh - 2 * p) / (rect[3] * nh);
        scale = Math.min(byWidth, byHeight, MAX_SCALE);
        // On a small frame a wide or tall part would be too small to read:
        // hold it at a readable size and show it from its top left corner.
        if (!keepWhole && scale < READABLE * 0.8) {
          fromLeft = byWidth < READABLE;
          fromTop = byHeight < READABLE;
          scale = READABLE;
        }
        if (!whole) scale = Math.max(scale, base);
      }

      const iw = nw * scale;
      const ih = nh * scale;
      let tx = fromLeft ? p - region[0] * iw : fw / 2 - (region[0] + region[2] / 2) * iw;
      let ty = fromTop ? p - region[1] * ih : fh / 2 - (region[1] + region[3] / 2) * ih;
      tx = iw <= fw ? (fw - iw) / 2 : Math.min(0, Math.max(fw - iw, tx));
      ty = ih <= fh ? (fh - ih) / 2 : Math.min(0, Math.max(fh - ih, ty));

      return { tx, ty, iw, ih, ratio: scale / base };
    }

    function place(img, g, animate) {
      img.classList.toggle('no-move', !animate);
      img.style.transform = `translate(${g.tx.toFixed(2)}px, ${g.ty.toFixed(2)}px) scale(${g.ratio.toFixed(4)})`;
      if (!animate) void img.offsetWidth;
    }

    // Each capture is laid out at the size that fits it whole; zooming is transform only.
    function sizeShots() {
      const fw = frame.clientWidth;
      const fh = frame.clientHeight;
      Object.values(shots).forEach((img) => {
        const [nw, nh] = natural(img);
        img.style.width = `${(nw * Math.min(fw / nw, fh / nh)).toFixed(2)}px`;
      });
    }

    function show(animate) {
      const part = PARTS[current];
      const img = shots[part.shot];
      const move = animate && !reduceMotion;
      loadShot(img);

      window.clearTimeout(markTimer);
      mark.classList.remove('is-on');

      if (img !== activeImg) {
        place(img, fit(img, null), false);
        activeImg.classList.remove('is-on');
        img.classList.add('is-on');
        activeImg = img;
      }
      Object.values(shots).forEach((shot) => shot.setAttribute('aria-hidden', String(shot !== img)));

      geometry = wide ? fit(img, null) : fit(img, part.rect, part.pad, part.keepWhole);
      place(img, geometry, move);
      frame.classList.toggle('is-wide', wide || current === 'window');

      if (glow && !reduceMotion) {
        const [x, y, w, h] = wide ? [0, 0, 1, 1] : part.rect;
        const lean = (start, size) => ((start + size / 2 - 0.5) * LIGHT_REACH).toFixed(2);
        glow.style.transform = `translate(${lean(x, w)}%, ${lean(y, h)}%)`;
      }

      if (part.mark !== false) {
        const g = geometry;
        const [x, y, w, h] = part.rect;
        markTimer = window.setTimeout(() => {
          // Keep the frame a few pixels inside the stage so its edge is never clipped.
          const inset = 4;
          const left = Math.max(inset, g.tx + x * g.iw);
          const top = Math.max(inset, g.ty + y * g.ih);
          const right = Math.min(frame.clientWidth - inset, g.tx + (x + w) * g.iw);
          const bottom = Math.min(frame.clientHeight - inset, g.ty + (y + h) * g.ih);
          mark.style.transform = `translate(${left.toFixed(1)}px, ${top.toFixed(1)}px)`;
          mark.style.width = `${(right - left).toFixed(1)}px`;
          mark.style.height = `${(bottom - top).toFixed(1)}px`;
          mark.classList.add('is-on');
        }, move ? MARK_DELAY : 0);
      }
    }

    function select(name, { animate = true, focus = false } = {}) {
      const part = PARTS[name];
      if (!part) return;
      current = name;
      wide = false;

      tabs.forEach((tab) => {
        const on = tab.dataset.part === name;
        tab.classList.toggle('is-on', on);
        tab.setAttribute('aria-selected', String(on));
        tab.tabIndex = on ? 0 : -1;
        if (on) {
          frame.setAttribute('aria-labelledby', tab.id);
          if (focus) tab.focus({ preventScroll: true });
          // On small screens the list is a scrolling row: bring the selected part into it.
          if (tablist.scrollWidth > tablist.clientWidth) {
            tablist.scrollTo({
              left: tab.offsetLeft - tablist.clientWidth / 2 + tab.offsetWidth / 2,
              behavior: reduceMotion || !animate ? 'auto' : 'smooth'
            });
          }
        }
      });

      noteTitle.textContent = part.title;
      noteText.innerHTML = part.text;
      show(animate);
    }

    tabs.forEach((tab) => {
      tab.addEventListener('click', () => select(tab.dataset.part));
    });

    // Arrow keys move the selection, as they do in the app's own lists.
    tablist.addEventListener('keydown', (event) => {
      const index = tabs.findIndex((tab) => tab.dataset.part === current);
      let next = -1;
      if (event.key === 'ArrowDown' || event.key === 'ArrowRight') next = (index + 1) % tabs.length;
      else if (event.key === 'ArrowUp' || event.key === 'ArrowLeft') next = (index - 1 + tabs.length) % tabs.length;
      else if (event.key === 'Home') next = 0;
      else if (event.key === 'End') next = tabs.length - 1;
      if (next < 0) return;
      event.preventDefault();
      // No camera move from the keyboard: holding an arrow key should feel like a list, not a tour.
      select(tabs[next].dataset.part, { focus: true, animate: false });
    });

    // Clicking the window: a zoomed view pulls back; a whole view zooms to the part clicked.
    frame.addEventListener('click', (event) => {
      if (!geometry) return;
      if (!wide && current !== 'window') {
        wide = true;
        show(true);
        return;
      }
      const box = frame.getBoundingClientRect();
      const x = (event.clientX - box.left - geometry.tx) / geometry.iw;
      const y = (event.clientY - box.top - geometry.ty) / geometry.ih;
      const shot = PARTS[current].shot;
      const hit = Object.keys(PARTS).find((name) => {
        const part = PARTS[name];
        if (name === 'window' || part.shot !== shot) return false;
        const [rx, ry, rw, rh] = part.hit || part.rect;
        return x >= rx && x <= rx + rw && y >= ry && y <= ry + rh;
      });
      if (hit) select(hit);
    });

    // Deep link: ?part=inspector opens the tour on that part.
    const requested = new URLSearchParams(window.location.search).get('part');
    if (requested && PARTS[requested] && requested !== 'window') {
      loadShot(shots[PARTS[requested].shot]);
      current = requested;
    }

    let started = false;
    const observer = new ResizeObserver(() => {
      sizeShots();
      if (!started) {
        started = true;
        select(current, { animate: false });
      } else {
        show(false);
      }
    });
    observer.observe(frame);

    // The load moment: once the first capture is in, the window pulls back into full view.
    const first = shots[PARTS[current].shot];
    const ready = () => window.requestAnimationFrame(() => {
      void lens.offsetWidth; // make sure the zoomed starting state has been applied first
      lens.classList.add('is-ready');
      stage.classList.add('is-lit');
    });
    if (first.complete && first.naturalWidth) ready();
    else first.addEventListener('load', ready, { once: true });
    window.setTimeout(ready, 1400);

    // The other captures wait until the page has loaded, so they never compete with the first.
    const loadRest = () => Object.values(shots).forEach(loadShot);
    if (document.readyState === 'complete') loadRest();
    else window.addEventListener('load', loadRest, { once: true });
  }

  /* =======================================================
     2. The bar's Download button joins once the hero's has scrolled away
     ======================================================= */
  const bar = document.querySelector('.bar');
  const heroButton = document.querySelector('.hero .btn-primary');
  if (bar && heroButton && 'IntersectionObserver' in window) {
    new IntersectionObserver(
      ([entry]) => bar.classList.toggle('has-cta', !entry.isIntersecting),
      { rootMargin: `-${bar.offsetHeight}px 0px 0px 0px` }
    ).observe(heroButton);
  } else if (bar) {
    bar.classList.add('has-cta');
  }

  /* =======================================================
     3. Copy buttons: the Copy Path ledger and the checksum
     ======================================================= */
  const copyStatus = document.querySelector('[data-copy-status]');

  async function copyText(text, fallbackNode) {
    try {
      await navigator.clipboard.writeText(text);
      return true;
    } catch {
      // No clipboard access (an old browser, or a page opened from disk): select the text instead.
      if (fallbackNode) {
        const range = document.createRange();
        range.selectNodeContents(fallbackNode);
        const selection = window.getSelection();
        selection.removeAllRanges();
        selection.addRange(range);
      }
      return false;
    }
  }

  const rows = Array.from(document.querySelectorAll('[data-ledger] .row'));
  rows.forEach((row) => {
    row.addEventListener('click', async () => {
      const name = row.querySelector('.row-name').textContent;
      const copied = await copyText(row.dataset.copy, row.querySelector('code'));
      rows.forEach((other) => {
        other.classList.toggle('is-on', other === row);
        other.querySelector('.row-act').textContent = other === row ? (copied ? 'Copied' : 'Selected') : 'Copy';
      });
      if (copyStatus) {
        copyStatus.textContent = copied
          ? `Copied the ${name} format.`
          : `Selected the ${name} format. Press Command C to copy it.`;
      }
    });
  });

  document.querySelectorAll('[data-copy-label]').forEach((button) => {
    let timer = 0;
    button.addEventListener('click', async () => {
      const copied = await copyText(button.dataset.copy, button.closest('.sum').querySelector('code'));
      // Hold the button's width so the shorter label doesn't make it jump.
      if (!button.style.minWidth) button.style.minWidth = `${button.offsetWidth}px`;
      button.textContent = copied ? 'Copied' : (/Mac|iPhone|iPad/.test(navigator.userAgent) ? 'Selected, press ⌘C' : 'Selected, press Ctrl+C');
      window.clearTimeout(timer);
      timer = window.setTimeout(() => { button.textContent = button.dataset.copyLabel; }, 1600);
    });
  });

  // 4. Release facts. The page ships with the facts of the release it was written
  // for. When GitHub answers, show the latest release instead, so the version, size
  // and checksum always describe the file that /download serves.
  const release = (name) => document.querySelector(`[data-release="${name}"]`);
  if (release('sum') && window.fetch) {
    fetch('https://api.github.com/repos/dbreck/finderbreck/releases/latest', {
      headers: { Accept: 'application/vnd.github+json' }
    })
      .then((response) => (response.ok ? response.json() : null))
      .then((latest) => {
        if (!latest) return;
        const dmg = (latest.assets || []).find((asset) => asset.name === 'FinderBreck.dmg');
        const version = String(latest.tag_name || '').replace(/^v/, '');
        const sum = dmg && /^sha256:[0-9a-f]{64}$/.test(dmg.digest || '') ? dmg.digest.slice(7) : '';
        const published = new Date(latest.published_at);
        if (!/^\d+(\.\d+)+$/.test(version) || !sum || Number.isNaN(published.getTime())) return;
        release('version').textContent = version;
        release('date').textContent = published.toLocaleDateString('en-US', {
          year: 'numeric', month: 'long', day: 'numeric', timeZone: 'America/New_York'
        });
        release('size').textContent = `${Math.round(dmg.size / 1e6)} MB`;
        release('sum').textContent = sum;
        release('sum-copy').dataset.copy = sum;
        release('notes').href = `https://github.com/dbreck/finderbreck/releases/tag/v${version}`;
      })
      .catch(() => { /* keep the facts the page shipped with */ });
  }
})();
