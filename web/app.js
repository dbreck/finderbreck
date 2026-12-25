document.addEventListener("DOMContentLoaded", () => {
  // 1. Piece 2: Seam Compare Slider (Dual Pane & List vs Columns & Inspector)
  const seamStage = document.getElementById("seam-stage");
  const seamRange = document.getElementById("seam-range");
  const seamBtns = Array.from(document.querySelectorAll("[data-seam-to]"));

  function setSeam(val) {
    const clamped = Math.max(8, Math.min(92, Number(val) || 52));
    if (seamStage) seamStage.style.setProperty("--seam", `${clamped}%`);
    if (seamRange) seamRange.value = String(clamped);
    seamBtns.forEach((btn) => {
      const target = Number(btn.dataset.seamTo);
      const active =
        (target >= 75 && clamped >= 68) ||
        (target <= 25 && clamped <= 32) ||
        (target === 50 && clamped > 32 && clamped < 68);
      btn.classList.toggle("is-on", active);
    });
  }

  seamRange?.addEventListener("input", () => setSeam(seamRange.value));
  seamBtns.forEach((btn) => {
    btn.addEventListener("click", () => setSeam(btn.dataset.seamTo));
  });

  // 2. Piece 3: Live Quick Look Inline Markdown Workbench
  const initialMarkdown = `# Northstar Launch Notes

Copy clean plain text with \`⌘C\`, search with \`⌘F\`, or click **Edit** to format and save with \`⌘S\`.

## Checklist
- [x] Export hero shots to **WebP**
- [x] Verify **Display P3** palette tokens
- [ ] Push v0.1.12 release build`;

  let markdown = initialMarkdown;
  let qlMode = "formatted";
  let qlEditing = false;

  const qlModeBtns = Array.from(document.querySelectorAll("#ql-workbench [data-ql-mode]"));
  const qlEditBtn = document.getElementById("ql-edit-btn");
  const qlCopyBtn = document.getElementById("ql-copy-btn");
  const qlResetBtn = document.getElementById("ql-reset-btn");
  const qlMdBar = document.getElementById("ql-mdbar");
  const qlRendered = document.getElementById("ql-rendered");
  const qlEditor = document.getElementById("ql-editor");
  const qlStatus = document.getElementById("ql-status");
  const qlBytes = document.getElementById("ql-bytes");

  function escapeHTML(str) {
    return str.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  }

  function formatInline(text) {
    return escapeHTML(text)
      .replace(/`([^`]+)`/g, "<code>$1</code>")
      .replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>")
      .replace(/\*([^*]+)\*/g, "<em>$1</em>")
      .replace(/\[([^\]]+)\]\((https?:\/\/[^)]+)\)/g, '<a href="$2" target="_blank" rel="noopener">$1</a>');
  }

  function renderMarkdownHTML(src) {
    return src.split("\n").map((line) => {
      const t = line.trim();
      if (!t) return "";
      if (t.startsWith("# ")) return `<h3>${formatInline(t.slice(2))}</h3>`;
      if (t.startsWith("## ")) return `<h4>${formatInline(t.slice(3))}</h4>`;
      if (t.startsWith("- [x] ") || t.startsWith("- [X] ")) return `<div class="ql-li">☑ ${formatInline(t.slice(6))}</div>`;
      if (t.startsWith("- [ ] ")) return `<div class="ql-li">☐ ${formatInline(t.slice(6))}</div>`;
      if (t.startsWith("- ")) return `<div class="ql-li">• ${formatInline(t.slice(2))}</div>`;
      return `<p>${formatInline(t)}</p>`;
    }).join("");
  }

  function syncWorkbench(savedNote = "") {
    qlModeBtns.forEach((b) => b.classList.toggle("is-on", b.dataset.qlMode === qlMode));
    if (qlBytes) qlBytes.textContent = `${new TextEncoder().encode(markdown).length} bytes`;

    if (qlEditing) {
      if (qlRendered) qlRendered.hidden = true;
      if (qlEditor) {
        qlEditor.hidden = false;
        if (qlEditor.value !== markdown) qlEditor.value = markdown;
      }
      if (qlMdBar) qlMdBar.hidden = qlMode !== "formatted";
      if (qlEditBtn) qlEditBtn.textContent = "Save";
      if (qlStatus) qlStatus.textContent = qlMode === "formatted"
        ? "Editing Markdown · toolbar active · press Save to apply"
        : "Editing Raw text · press Save to apply";
    } else {
      if (qlEditor) qlEditor.hidden = true;
      if (qlMdBar) qlMdBar.hidden = true;
      if (qlRendered) {
        qlRendered.hidden = false;
        qlRendered.innerHTML = qlMode === "formatted"
          ? renderMarkdownHTML(markdown)
          : `<pre class="ql-raw-pre">${escapeHTML(markdown)}</pre>`;
      }
      if (qlEditBtn) qlEditBtn.textContent = "Edit";
      if (qlStatus) qlStatus.textContent = savedNote || "Previewing sample · click Edit to modify in place";
    }
  }

  qlModeBtns.forEach((btn) => {
    btn.addEventListener("click", () => {
      qlMode = btn.dataset.qlMode || "formatted";
      syncWorkbench();
    });
  });

  qlEditor?.addEventListener("input", () => {
    markdown = qlEditor.value;
    if (qlBytes) qlBytes.textContent = `${new TextEncoder().encode(markdown).length} bytes`;
  });

  qlEditBtn?.addEventListener("click", () => {
    if (qlEditing) {
      markdown = qlEditor?.value ?? markdown;
      qlEditing = false;
      syncWorkbench("Saved sample changes");
    } else {
      qlEditing = true;
      syncWorkbench();
      qlEditor?.focus();
    }
  });

  qlCopyBtn?.addEventListener("click", async () => {
    try { await navigator.clipboard.writeText(markdown); } catch { /* ignore */ }
    qlCopyBtn.textContent = "Copied";
    window.setTimeout(() => { qlCopyBtn.textContent = "Copy"; }, 1200);
  });

  qlResetBtn?.addEventListener("click", () => {
    markdown = initialMarkdown;
    qlEditing = false;
    qlMode = "formatted";
    syncWorkbench("Sample reset to original");
  });

  qlMdBar?.querySelectorAll("button[data-md]").forEach((btn) => {
    btn.addEventListener("click", () => {
      if (!qlEditor) return;
      const start = qlEditor.selectionStart;
      const end = qlEditor.selectionEnd;
      const sel = qlEditor.value.slice(start, end);
      let insert = sel;
      switch (btn.dataset.md) {
        case "h2": insert = `## ${sel || "Section heading"}`; break;
        case "bold": insert = `**${sel || "bold text"}**`; break;
        case "italic": insert = `*${sel || "italic text"}*`; break;
        case "code": insert = `\`${sel || "code"}\``; break;
        case "check": insert = `- [ ] ${sel || "New task"}`; break;
        case "link": insert = `[${sel || "link"}](https://finderbreck.app)`; break;
      }
      qlEditor.setRangeText(insert, start, end, "select");
      markdown = qlEditor.value;
      qlEditor.focus();
      if (qlBytes) qlBytes.textContent = `${new TextEncoder().encode(markdown).length} bytes`;
    });
  });

  syncWorkbench();

  // 3. Piece 5: Copy Path Format Switcher
  const pathPills = Array.from(document.querySelectorAll("#path-pills button[data-path]"));
  const pathCode = document.getElementById("path-output-code");
  const pathCopyBtn = document.getElementById("path-copy-btn");

  pathPills.forEach((pill) => {
    pill.addEventListener("click", () => {
      pathPills.forEach((p) => p.classList.toggle("is-on", p === pill));
      if (pathCode) pathCode.textContent = pill.dataset.path || "";
    });
  });

  pathCopyBtn?.addEventListener("click", async () => {
    const val = pathCode?.textContent || "";
    try { await navigator.clipboard.writeText(val); } catch { /* ignore */ }
    pathCopyBtn.textContent = "Copied";
    window.setTimeout(() => { pathCopyBtn.textContent = "Copy path"; }, 1200);
  });

  // 4. Piece 5: Clickable #HEX Swatches
  const swatchBtns = Array.from(document.querySelectorAll(".swatch-btn[data-copy]"));
  const swatchFeedback = document.getElementById("swatch-feedback");
  swatchBtns.forEach((btn) => {
    btn.addEventListener("click", async () => {
      const hex = btn.dataset.copy || "";
      try {
        await navigator.clipboard.writeText(hex);
        if (swatchFeedback) swatchFeedback.textContent = `Copied ${hex} to clipboard.`;
      } catch {
        if (swatchFeedback) swatchFeedback.textContent = `Selected ${hex}.`;
      }
    });
  });

  // 5. Piece 6: External Edit Conflict Guard Demo
  const guardTrigger = document.getElementById("guard-trigger");
  const guardSave = document.getElementById("guard-save");
  const guardReload = document.getElementById("guard-reload");
  const guardState = document.getElementById("guard-state");
  let diskChanged = false;

  guardTrigger?.addEventListener("click", () => {
    diskChanged = true;
    if (guardState) {
      guardState.textContent = "Another app modified README.md on disk (mtime changed). Try clicking Save draft.";
      guardState.classList.add("is-warn");
    }
  });

  guardSave?.addEventListener("click", () => {
    if (!guardState) return;
    if (diskChanged) {
      guardState.textContent = "Save refused: file changed on disk since you opened it. Your draft is still intact.";
      guardState.classList.add("is-warn");
      if (guardReload) guardReload.hidden = false;
    } else {
      guardState.textContent = "File stamp verified. Saved cleanly via guarded queue.";
      guardState.classList.remove("is-warn");
    }
  });

  guardReload?.addEventListener("click", () => {
    diskChanged = false;
    if (guardReload) guardReload.hidden = true;
    if (guardState) {
      guardState.textContent = "Reloaded latest stamp from disk. Ready to save again.";
      guardState.classList.remove("is-warn");
    }
  });
});
