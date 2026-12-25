(() => {
  'use strict';

  /* =======================================================
     1. Piece 2: Live Dual-Pane vs Columns split comparison
     ======================================================= */
  const compareViewport = document.querySelector('[data-compare-viewport]');
  const compareRange = document.querySelector('[data-compare-range]');
  const compareReadout = document.querySelector('[data-compare-readout]');
  const comparePresets = Array.from(document.querySelectorAll('[data-compare-preset]'));

  function setSplit(pct) {
    const clamped = Math.max(6, Math.min(94, Number(pct) || 52));
    if (compareViewport) compareViewport.style.setProperty('--split', `${clamped}%`);
    if (compareRange) compareRange.value = String(clamped);
    if (compareReadout) {
      compareReadout.textContent = `${clamped}% Dual Pane · ${100 - clamped}% Columns`;
    }
    for (const btn of comparePresets) {
      const target = Number(btn.dataset.comparePreset);
      btn.classList.toggle('is-active', Math.abs(target - clamped) <= 3);
    }
  }

  if (compareRange) {
    compareRange.addEventListener('input', () => setSplit(compareRange.value));
    for (const btn of comparePresets) {
      btn.addEventListener('click', () => setSplit(btn.dataset.comparePreset));
    }
    setSplit(52);
  }

  /* =======================================================
     2. Piece 3: Interactive Quick Look Markdown Workbench
     ======================================================= */
  const SAMPLE_MD = `## Release Checklist (v0.1.12)

Press **Space** on any Markdown file to select text, copy cleanly, or switch straight into inline editing.

### What shipped
- Selectable \`Formatted\` and \`Raw\` Quick Look modes
- Inline **Edit** button that flips to **Save** with \`⌘S\`
- Markdown toolbar for headings, bold, italic, code, checklists, and links
- [x] FileStamp check refuses to overwrite external disk changes`;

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
    const resetBtn = document.querySelector('[data-ql-reset]');
    const statusEl = document.querySelector('[data-ql-status]');

    let savedText = SAMPLE_MD;
    let draftText = SAMPLE_MD;
    let mode = 'formatted';
    let editing = false;

    function escapeHtml(str) {
      return str
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;');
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

      const closeList = () => {
        if (inList) {
          html += '</ul>';
          inList = false;
        }
      };

      for (const line of lines) {
        const trimmed = line.trim();
        if (!trimmed) {
          closeList();
          continue;
        }
        if (trimmed.startsWith('### ')) {
          closeList();
          html += `<h3>${inlineMd(trimmed.slice(4))}</h3>`;
        } else if (trimmed.startsWith('## ')) {
          closeList();
          html += `<h2>${inlineMd(trimmed.slice(3))}</h2>`;
        } else if (/^- \[( |x|X)\] /.test(trimmed)) {
          if (!inList) { html += '<ul>'; inList = true; }
          const checked = trimmed[3].toLowerCase() === 'x';
          html += `<li>${checked ? '☑' : '☐'} ${inlineMd(trimmed.slice(6))}</li>`;
        } else if (trimmed.startsWith('- ')) {
          if (!inList) { html += '<ul>'; inList = true; }
          html += `<li>${inlineMd(trimmed.slice(2))}</li>`;
        } else {
          closeList();
          html += `<p>${inlineMd(trimmed)}</p>`;
        }
      }
      closeList();
      return html;
    }

    function syncView() {
      const isDirty = draftText !== savedText;
      dirtyEl.hidden = !isDirty;

      for (const btn of modeBtns) {
        const active = btn.dataset.qlMode === mode;
        btn.classList.toggle('is-active', active);
        btn.setAttribute('aria-pressed', String(active));
      }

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

    for (const btn of modeBtns) {
      btn.addEventListener('click', () => {
        mode = btn.dataset.qlMode;
        syncView();
      });
    }

    editorEl.addEventListener('input', () => {
      draftText = editorEl.value;
      dirtyEl.hidden = draftText === savedText;
    });

    toggleBtn.addEventListener('click', () => {
      if (!editing) {
        editing = true;
        draftText = savedText;
        syncView();
        editorEl.focus();
        if (statusEl) statusEl.textContent = 'Editing sample — use toolbar buttons or type, then click Save.';
      } else {
        savedText = editorEl.value;
        draftText = savedText;
        editing = false;
        syncView();
        if (statusEl) statusEl.textContent = 'Saved to sample preview.';
      }
    });

    for (const btn of mdBtns) {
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
    }

    copyBtn.addEventListener('click', async () => {
      const text = editing ? editorEl.value : savedText;
      try {
        await navigator.clipboard.writeText(text);
        copyBtn.textContent = 'Copied';
        setTimeout(() => { copyBtn.textContent = 'Copy'; }, 1400);
      } catch {
        if (statusEl) statusEl.textContent = 'Select text inside the preview to copy.';
      }
    });

    if (resetBtn) {
      resetBtn.addEventListener('click', () => {
        savedText = SAMPLE_MD;
        draftText = SAMPLE_MD;
        editing = false;
        mode = 'formatted';
        syncView();
        if (statusEl) statusEl.textContent = 'Sample reset to original README.md.';
      });
    }

    syncView();
  }

  /* =======================================================
     3. Piece 5: 11 Copy Path Formats + Media Swatches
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

    if (pathCopy) {
      pathCopy.addEventListener('click', async () => {
        try {
          await navigator.clipboard.writeText(PATH_FORMATS[activePathIdx][1]);
          pathCopy.textContent = 'Copied';
          setTimeout(() => { pathCopy.textContent = 'Copy'; }, 1300);
        } catch {
          pathCopy.textContent = 'Select path';
        }
      });
    }
  }

  const swatches = document.querySelectorAll('[data-swatches] .swatch-chip');
  const swatchStatus = document.querySelector('[data-swatch-status]');
  for (const sw of swatches) {
    sw.addEventListener('click', async () => {
      const hex = sw.dataset.hex;
      try {
        await navigator.clipboard.writeText(hex);
        if (swatchStatus) swatchStatus.textContent = `Copied ${hex} to clipboard.`;
      } catch {
        if (swatchStatus) swatchStatus.textContent = `Selected ${hex}.`;
      }
    });
  }

  /* =======================================================
     4. Piece 6: External File Edit Guard (FileStamp demo)
     ======================================================= */
  const guardRoot = document.querySelector('[data-guard-demo]');
  if (guardRoot) {
    const stateEl = guardRoot.querySelector('[data-guard-state]');
    const logEl = guardRoot.querySelector('[data-guard-log]');
    const touchBtn = guardRoot.querySelector('[data-guard-touch]');
    const saveBtn = guardRoot.querySelector('[data-guard-save]');
    const reloadBtn = guardRoot.querySelector('[data-guard-reload]');

    let externalChanged = false;

    touchBtn.addEventListener('click', () => {
      externalChanged = true;
      stateEl.textContent = 'Disk file changed externally (mtime +4s · 1,468 bytes). Your Quick Look draft is still open.';
      logEl.className = 'guard-log is-warn';
      logEl.textContent = 'External edit detected on disk. Now try clicking Save draft.';
    });

    saveBtn.addEventListener('click', () => {
      if (externalChanged) {
        logEl.className = 'guard-log is-warn';
        logEl.textContent = 'Write blocked: FileStamp mismatch. Your draft was kept intact—copy your edits or click Reload from disk.';
      } else {
        logEl.className = 'guard-log is-ok';
        logEl.textContent = 'Stamp verified (inode 48291). Atomic save succeeded.';
      }
    });

    reloadBtn.addEventListener('click', () => {
      externalChanged = false;
      stateEl.textContent = 'Reloaded latest disk contents. File stamp synced (inode 48291 · 1,468 bytes).';
      logEl.className = 'guard-log is-ok';
      logEl.textContent = 'Synced with disk—safe to edit and save again.';
    });
  }

  /* =======================================================
     5. Piece 7: Full-bleed Workspace Stage Switcher
     ======================================================= */
  const STAGE_SHOTS = [
    {
      src: 'assets/shots/3-terminal-palette.webp',
      alt: 'FinderBreck showing the Command Palette and embedded terminal drawer'
    },
    {
      src: 'assets/shots/2-dual-list.webp',
      alt: 'FinderBreck in Dual-Pane List view comparing two folders side by side'
    },
    {
      src: 'assets/shots/1-columns-inspector.webp',
      alt: 'FinderBreck in Miller Columns view with Media Inspector and extracted swatches'
    }
  ];

  const stageRoot = document.querySelector('[data-stage]');
  if (stageRoot) {
    const imgEl = stageRoot.querySelector('[data-stage-img]');
    const tabs = Array.from(stageRoot.querySelectorAll('[data-stage-idx]'));

    function selectStage(idx) {
      const shot = STAGE_SHOTS[idx] || STAGE_SHOTS[0];
      imgEl.src = shot.src;
      imgEl.alt = shot.alt;
      tabs.forEach((tab, i) => {
        const active = i === idx;
        tab.classList.toggle('is-active', active);
        tab.setAttribute('aria-selected', String(active));
      });
    }

    tabs.forEach((tab, idx) => {
      tab.addEventListener('click', () => selectStage(idx));
      tab.addEventListener('keydown', (e) => {
        if (e.key === 'ArrowRight') {
          const next = (idx + 1) % tabs.length;
          selectStage(next);
          tabs[next].focus();
        } else if (e.key === 'ArrowLeft') {
          const prev = (idx - 1 + tabs.length) % tabs.length;
          selectStage(prev);
          tabs[prev].focus();
        }
      });
    });
  }

  /* =======================================================
     6. Piece 8: SHA-256 Copy button
     ======================================================= */
  document.querySelectorAll('[data-copy-text]').forEach((btn) => {
    btn.addEventListener('click', async () => {
      const original = btn.textContent;
      try {
        await navigator.clipboard.writeText(btn.dataset.copyText || '');
        btn.textContent = 'Copied';
        setTimeout(() => { btn.textContent = original; }, 1400);
      } catch {
        btn.textContent = 'Select SHA';
      }
    });
  });
})();
