(() => {
  'use strict';

  const reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  /* =======================================================
     1. Mobile Navigation Drawer
     ======================================================= */
  const menuToggle = document.querySelector('[data-menu-toggle]');
  const mobileMenu = document.getElementById('mobile-menu');
  if (menuToggle && mobileMenu) {
    menuToggle.addEventListener('click', () => {
      const open = mobileMenu.hidden;
      mobileMenu.hidden = !open;
      menuToggle.setAttribute('aria-expanded', String(open));
    });
    mobileMenu.querySelectorAll('a').forEach((link) => {
      link.addEventListener('click', () => {
        mobileMenu.hidden = true;
        menuToggle.setAttribute('aria-expanded', 'false');
      });
    });
  }

  /* =======================================================
     2. Hero 5-Mode Interactive Stage + Sliding Pink Pill
     ======================================================= */
  const HERO_CAPTIONS = [
    'Press <kbd>⌘K</kbd> for the Command Palette or <kbd>⌃`</kbd> for an embedded zsh terminal that tracks your active folder.',
    'Navigate deeply nested folders in Miller Columns with live pixel dimensions, EXIF, and extracted color swatches pinned on the right.',
    'Split any tab into two independent panes with <kbd>⌥⌘P</kbd> to copy, compare, or run FolderSync side by side.',
    'Press <kbd>Space</kbd> on any Markdown file to select text, toggle Formatted/Raw, or click Edit to format and save in place.',
    'Press <kbd>⌘J</kbd> to tune list columns, icon size, preview width, and folder-first sorting independently per view mode.'
  ];

  const heroTabWrap = document.querySelector('[data-hero-tabs]');
  const heroIndicator = document.querySelector('[data-hero-indicator]');
  const heroTabs = Array.from(document.querySelectorAll('[data-hero-idx]'));
  const heroShots = Array.from(document.querySelectorAll('[data-hero-shot]'));
  const heroCaption = document.querySelector('[data-hero-caption]');
  let activeHeroIdx = 0;

  function positionIndicator(tabEl) {
    if (!heroIndicator || !heroTabWrap || !tabEl) return;
    heroIndicator.style.width = `${tabEl.offsetWidth}px`;
    heroIndicator.style.transform = `translateX(${tabEl.offsetLeft - 5}px)`;
  }

  function selectHeroMode(idx) {
    activeHeroIdx = idx;
    heroTabs.forEach((btn, i) => {
      const active = i === idx;
      btn.classList.toggle('is-active', active);
      btn.setAttribute('aria-selected', String(active));
      if (active) positionIndicator(btn);
    });
    heroShots.forEach((img, i) => {
      img.classList.toggle('is-visible', i === idx);
    });
    if (heroCaption) {
      heroCaption.innerHTML = HERO_CAPTIONS[idx] || HERO_CAPTIONS[0];
    }
  }

  if (heroTabs.length) {
    heroTabs.forEach((btn, idx) => {
      btn.addEventListener('click', () => selectHeroMode(idx));
    });
    window.addEventListener('resize', () => positionIndicator(heroTabs[activeHeroIdx]));
    requestAnimationFrame(() => positionIndicator(heroTabs[0]));

    // Keys 1-5 switch hero view when not typing in an input/textarea
    window.addEventListener('keydown', (e) => {
      const tag = (document.activeElement?.tagName || '').toLowerCase();
      if (tag === 'input' || tag === 'textarea' || e.metaKey || e.ctrlKey || e.altKey) return;
      const num = Number(e.key);
      if (num >= 1 && num <= heroTabs.length) {
        selectHeroMode(num - 1);
      }
    });
  }

  // Subtle pointer-reactive specular light + gentle optical tilt on hero stage
  const tiltStage = document.querySelector('[data-tilt-stage]');
  if (tiltStage && !reducedMotion && window.matchMedia('(hover: hover)').matches) {
    tiltStage.addEventListener('pointermove', (e) => {
      const rect = tiltStage.getBoundingClientRect();
      const px = (e.clientX - rect.left) / rect.width;
      const py = (e.clientY - rect.top) / rect.height;
      tiltStage.style.setProperty('--mx', `${(px * 100).toFixed(1)}%`);
      tiltStage.style.setProperty('--my', `${(py * 100).toFixed(1)}%`);
      const rx = (0.5 - py) * 3.2;
      const ry = (px - 0.5) * 3.2;
      tiltStage.style.transform = `perspective(1400px) rotateX(${rx.toFixed(2)}deg) rotateY(${ry.toFixed(2)}deg)`;
    });
    tiltStage.addEventListener('pointerleave', () => {
      tiltStage.style.transform = '';
    });
  }

  /* =======================================================
     3. Chapter 2: Draggable Dual-Pane vs Columns Curtain
     ======================================================= */
  const compareViewport = document.querySelector('[data-compare-viewport]');
  const compareRange = document.querySelector('[data-compare-range]');
  const compareReadout = document.querySelector('[data-compare-readout]');
  const comparePresets = Array.from(document.querySelectorAll('[data-compare-preset]'));

  function setCompareSplit(pct) {
    const val = Math.max(5, Math.min(95, Number(pct) || 50));
    if (compareViewport) compareViewport.style.setProperty('--split', `${val}%`);
    if (compareRange) compareRange.value = String(val);
    if (compareReadout) compareReadout.textContent = `${val}% Dual Pane · ${100 - val}% Columns`;
    comparePresets.forEach((btn) => {
      const target = Number(btn.dataset.comparePreset);
      btn.classList.toggle('is-active', Math.abs(target - val) <= 3);
    });
  }

  if (compareRange) {
    compareRange.addEventListener('input', () => setCompareSplit(compareRange.value));
    comparePresets.forEach((btn) => {
      btn.addEventListener('click', () => setCompareSplit(btn.dataset.comparePreset));
    });
    setCompareSplit(50);
  }

  /* =======================================================
     4. Chapter 3: Interactive Quick Look Markdown Workbench
     ======================================================= */
  const SAMPLE_MD = `## Release Notes — v0.1.13

Press **Space** on any Markdown file to select text, copy cleanly, or flip straight into inline editing.

### What shipped
- Selectable \`Formatted\` and \`Raw\` Quick Look modes
- One-click **Edit** button that turns into **Save** (\`⌘S\`)
- Markdown formatting bar for headings, bold, italic, code, checklists, and links
- [x] FileStamp check refuses to overwrite external changes on disk`;

  const qlRoot = document.querySelector('[data-ql-demo]');
  if (qlRoot) {
    const formattedEl = qlRoot.querySelector('[data-ql-formatted]');
    const editorEl = qlRoot.querySelector('[data-ql-editor]');
    const toolbarEl = qlRoot.querySelector('[data-ql-toolbar]');
    const dirtyEl = qlRoot.querySelector('[data-ql-dirty]');
    const copyBtn = qlRoot.querySelector('[data-ql-copy]');
    const toggleBtn = qlRoot.querySelector('[data-ql-toggle-edit]');
    const modeBtns = Array.from(qlRoot.querySelectorAll('[data-ql-mode]'));
    const mdBtns = Array.from(qlRoot.querySelectorAll('[data-md-action]'));
    const conflictBtn = qlRoot.querySelector('[data-ql-conflict]');
    const resetBtn = qlRoot.querySelector('[data-ql-reset]');
    const statusEl = qlRoot.querySelector('[data-ql-status]');

    let savedText = SAMPLE_MD;
    let draftText = SAMPLE_MD;
    let mode = 'formatted';
    let editing = false;
    let diskConflict = false;

    function escapeHtml(str) {
      return str.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
    }

    function inlineMd(str) {
      return escapeHtml(str)
        .replace(/`([^`]+)`/g, '<code>$1</code>')
        .replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>')
        .replace(/\*([^*]+)\*/g, '<em>$1</em>')
        .replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, '<a href="$2" target="_blank" rel="noopener">$1</a>');
    }

    function renderMarkdown(md) {
      const lines = md.split('\n');
      let html = '';
      let inList = false;
      const closeList = () => { if (inList) { html += '</ul>'; inList = false; } };

      for (const line of lines) {
        const t = line.trim();
        if (!t) { closeList(); continue; }
        if (t.startsWith('### ')) { closeList(); html += `<h3>${inlineMd(t.slice(4))}</h3>`; }
        else if (t.startsWith('## ')) { closeList(); html += `<h2>${inlineMd(t.slice(3))}</h2>`; }
        else if (/^- \[( |x|X)\] /.test(t)) {
          if (!inList) { html += '<ul>'; inList = true; }
          html += `<li>${t[3].toLowerCase() === 'x' ? '☑' : '☐'} ${inlineMd(t.slice(6))}</li>`;
        } else if (t.startsWith('- ')) {
          if (!inList) { html += '<ul>'; inList = true; }
          html += `<li>${inlineMd(t.slice(2))}</li>`;
        } else {
          closeList();
          html += `<p>${inlineMd(t)}</p>`;
        }
      }
      closeList();
      return html;
    }

    function setStatus(msg, tone = '') {
      if (!statusEl) return;
      statusEl.textContent = msg;
      statusEl.className = `ql-status-msg${tone ? ` is-${tone}` : ''}`;
    }

    function syncQuickLook() {
      dirtyEl.hidden = draftText === savedText;
      modeBtns.forEach((btn) => {
        const active = btn.dataset.qlMode === mode;
        btn.classList.toggle('is-active', active);
        btn.setAttribute('aria-pressed', String(active));
      });

      if (editing) {
        formattedEl.hidden = true;
        editorEl.hidden = false;
        editorEl.value = draftText;
        toolbarEl.hidden = mode !== 'formatted';
        toggleBtn.textContent = 'Save';
      } else {
        editorEl.hidden = true;
        toolbarEl.hidden = true;
        formattedEl.hidden = false;
        toggleBtn.textContent = 'Edit';
        if (mode === 'raw') {
          formattedEl.classList.add('is-raw');
          formattedEl.textContent = savedText;
        } else {
          formattedEl.classList.remove('is-raw');
          formattedEl.innerHTML = renderMarkdown(savedText);
        }
      }
    }

    modeBtns.forEach((btn) => {
      btn.addEventListener('click', () => {
        mode = btn.dataset.qlMode;
        syncQuickLook();
      });
    });

    editorEl.addEventListener('input', () => {
      draftText = editorEl.value;
      dirtyEl.hidden = draftText === savedText;
    });

    toggleBtn.addEventListener('click', () => {
      if (!editing) {
        editing = true;
        draftText = savedText;
        syncQuickLook();
        editorEl.focus();
        setStatus('Editing live — use the Markdown bar or type, then click Save.');
      } else if (diskConflict) {
        setStatus('Write blocked: FileStamp mismatch (file changed on disk). Draft preserved—click Reset to sync.', 'warn');
      } else {
        savedText = editorEl.value;
        draftText = savedText;
        editing = false;
        syncQuickLook();
        setStatus('Stamp verified (inode 48291). Atomic save succeeded.', 'ok');
      }
    });

    mdBtns.forEach((btn) => {
      btn.addEventListener('click', () => {
        const action = btn.dataset.mdAction;
        const start = editorEl.selectionStart;
        const end = editorEl.selectionEnd;
        const val = editorEl.value;
        const sel = val.slice(start, end) || 'text';
        let insert = sel;

        if (action === 'h2') insert = `\n## ${sel}`;
        else if (action === 'bold') insert = `**${sel}**`;
        else if (action === 'italic') insert = `*${sel}*`;
        else if (action === 'code') insert = `\`${sel}\``;
        else if (action === 'checklist') insert = `\n- [ ] ${sel}`;
        else if (action === 'link') insert = `[${sel}](https://finderbreck.app)`;

        editorEl.value = val.slice(0, start) + insert + val.slice(end);
        draftText = editorEl.value;
        editorEl.focus();
        editorEl.setSelectionRange(start + insert.length, start + insert.length);
        dirtyEl.hidden = draftText === savedText;
      });
    });

    copyBtn.addEventListener('click', async () => {
      const text = editing ? editorEl.value : savedText;
      try {
        await navigator.clipboard.writeText(text);
        copyBtn.textContent = 'Copied';
        setTimeout(() => { copyBtn.textContent = 'Copy'; }, 1300);
      } catch {
        setStatus('Select text inside the preview to copy.');
      }
    });

    conflictBtn.addEventListener('click', () => {
      diskConflict = true;
      if (!editing) {
        editing = true;
        draftText = savedText;
        syncQuickLook();
      }
      setStatus('Simulated external edit on disk (mtime +4s). Now click Save to test the FileStamp guard.', 'warn');
    });

    resetBtn.addEventListener('click', () => {
      savedText = SAMPLE_MD;
      draftText = SAMPLE_MD;
      editing = false;
      diskConflict = false;
      mode = 'formatted';
      syncQuickLook();
      setStatus('Synced with disk — sample reset to README.md.', 'ok');
    });

    syncQuickLook();
  }

  /* =======================================================
     5. Chapter 4: Bento Interactions (Copy Path, Swatches, Palette, Glow)
     ======================================================= */
  const PATH_FORMATS = [
    ['POSIX', '/Users/danny/Projects/northstar-theme/README.md'],
    ['Shell', '/Users/danny/Projects/northstar-theme/README.md'],
    ['Tilde', '~/Projects/northstar-theme/README.md'],
    ['Markdown', '[README.md](file:///Users/danny/Projects/northstar-theme/README.md)'],
    ['file://', 'file:///Users/danny/Projects/northstar-theme/README.md'],
    ['Relative', 'northstar-theme/README.md'],
    ['Folder', '/Users/danny/Projects/northstar-theme'],
    ['Filename', 'README.md'],
    ['Stem', 'README'],
    ['JSON', '"/Users/danny/Projects/northstar-theme/README.md"'],
    ['Terminal cd', 'cd "/Users/danny/Projects/northstar-theme"']
  ];

  const chipsWrap = document.querySelector('[data-path-chips]');
  const pathOutput = document.querySelector('[data-path-output]');
  const pathCopy = document.querySelector('[data-path-copy]');
  let activePathIdx = 0;

  if (chipsWrap && pathOutput) {
    PATH_FORMATS.forEach(([label], idx) => {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = `path-chip${idx === 0 ? ' is-active' : ''}`;
      btn.textContent = label;
      btn.addEventListener('click', () => {
        activePathIdx = idx;
        pathOutput.textContent = PATH_FORMATS[idx][1];
        chipsWrap.querySelectorAll('.path-chip').forEach((el, i) => {
          el.classList.toggle('is-active', i === idx);
        });
      });
      chipsWrap.appendChild(btn);
    });
    pathOutput.textContent = PATH_FORMATS[0][1];

    pathCopy?.addEventListener('click', async () => {
      try {
        await navigator.clipboard.writeText(PATH_FORMATS[activePathIdx][1]);
        pathCopy.textContent = 'Copied';
        setTimeout(() => { pathCopy.textContent = 'Copy'; }, 1200);
      } catch {
        pathCopy.textContent = 'Select';
      }
    });
  }

  // Swatches
  const swatchStatus = document.querySelector('[data-swatch-status]');
  document.querySelectorAll('[data-swatches] .swatch-btn').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const hex = btn.dataset.hex;
      try {
        await navigator.clipboard.writeText(hex);
        if (swatchStatus) swatchStatus.textContent = `Copied ${hex} to clipboard`;
      } catch {
        if (swatchStatus) swatchStatus.textContent = `Selected ${hex}`;
      }
    });
  });

  // Live Command Palette Simulator
  const COMMANDS = [
    ['Toggle Dual-Pane Split', '⌥⌘P', 'dual split pane compare'],
    ['Quick Look & Edit Markdown', 'Space', 'quick look markdown edit preview'],
    ['Toggle Embedded zsh Terminal', '⌃`', 'terminal zsh shell cli'],
    ['Batch Optimize Images to WebP / AVIF', 'Context', 'webp avif png jpg image optimize compress'],
    ['Open FolderSync Diff', '⇧⌘Y', 'sync folder diff mirror'],
    ['Copy Path (11 Formats)', '⇧⌘C', 'copy path posix shell markdown'],
    ['Jump to Local WP Sites', 'Sidebar', 'local wp wordpress sites'],
    ['View Options (Columns & Sort)', '⌘J', 'view options sort columns git']
  ];

  const paletteInput = document.querySelector('[data-palette-input]');
  const paletteList = document.querySelector('[data-palette-list]');

  function renderPalette(query = '') {
    if (!paletteList) return;
    const q = query.trim().toLowerCase();
    const matches = COMMANDS.filter(([name, key, tags]) => {
      if (!q) return true;
      return `${name} ${key} ${tags}`.toLowerCase().includes(q);
    }).slice(0, 5);

    paletteList.innerHTML = matches.length
      ? matches.map(([name, key]) => `<li><span>${name}</span><kbd>${key}</kbd></li>`).join('')
      : '<li><span>No matching command</span><kbd>Esc</kbd></li>';
  }

  if (paletteList) {
    renderPalette();
    paletteInput?.addEventListener('input', () => renderPalette(paletteInput.value));
  }

  // Subtle pointer spotlight on Bento cards
  const bento = document.querySelector('[data-bento]');
  if (bento && !reducedMotion && window.matchMedia('(hover: hover)').matches) {
    bento.querySelectorAll('.bento-card').forEach((card) => {
      card.addEventListener('pointermove', (e) => {
        const rect = card.getBoundingClientRect();
        card.style.setProperty('--bx', `${(e.clientX - rect.left).toFixed(0)}px`);
        card.style.setProperty('--by', `${(e.clientY - rect.top).toFixed(0)}px`);
      });
    });
  }

  /* =======================================================
     6. Lightbox & SHA-256 Copy
     ======================================================= */
  const lightbox = document.querySelector('[data-lightbox]');
  const lightboxImg = document.querySelector('[data-lightbox-img]');
  const lightboxClose = document.querySelector('[data-lightbox-close]');

  document.querySelectorAll('[data-lightbox-open]').forEach((btn) => {
    btn.addEventListener('click', () => {
      if (!lightbox || !lightboxImg) return;
      lightboxImg.src = btn.dataset.lightboxOpen;
      lightbox.showModal();
    });
  });

  lightboxClose?.addEventListener('click', () => lightbox?.close());
  lightbox?.addEventListener('click', (e) => {
    if (e.target === lightbox) lightbox.close();
  });

  document.querySelectorAll('[data-copy-text]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const prev = btn.textContent;
      try {
        await navigator.clipboard.writeText(btn.dataset.copyText || '');
        btn.textContent = 'Copied';
        setTimeout(() => { btn.textContent = prev; }, 1300);
      } catch {
        btn.textContent = 'Select';
      }
    });
  });
})();
