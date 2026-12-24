document.addEventListener("DOMContentLoaded", () => {
  // ============================================================
  // 1. REAL-APP HERO SHOWCASE (DIRECT A -> B + SUBTLE 3D TILT)
  // ============================================================
  const dockButtons = Array.from(document.querySelectorAll('#showcase-dock .dock-btn[role="tab"]'));
  const shotLayers = Array.from(document.querySelectorAll(".shot-layer[data-shot]"));
  const captionEl = document.getElementById("showcase-caption");

  const captions = {
    columns: "Physical folder tabs, custom Favorites groups, 3-column navigation, and a zero-flicker Media Inspector with one-click #HEX swatches and Copy\u00a0Path.",
    quicklook: "Press Spacebar on Markdown or code to select and copy clean plain text, toggle Formatted or Raw, search with ⌘F, or click Edit to format and save with\u00a0⌘S.",
    dual: "Expand folders inline in List View across 20 sortable columns while comparing or dragging files alongside a second pane in List, Column, or Icon\u00a0View.",
    palette: "Tap ⌘K to fuzzy-jump across favorites, open tabs, and commands while an idle-safe embedded zsh terminal follows your active\u00a0folder.",
    views: "Press ⌘J to dial in live interface zoom, custom fonts, text and icon sizes, row density, and all 20 List View columns, remembered per\u00a0folder."
  };

  function activateShot(key, focusTab = false) {
    dockButtons.forEach((btn) => {
      const isSelected = btn.dataset.shot === key;
      btn.setAttribute("aria-selected", String(isSelected));
      btn.tabIndex = isSelected ? 0 : -1;
      if (isSelected && focusTab) btn.focus();
    });

    shotLayers.forEach((layer) => {
      const isTarget = layer.dataset.shot === key;
      if (isTarget) {
        layer.hidden = false;
        // Force a frame so CSS transitions animate cleanly from initial state
        window.requestAnimationFrame(() => {
          layer.classList.add("is-active");
        });
      } else {
        layer.classList.remove("is-active");
        layer.hidden = true;
      }
    });

    if (captionEl && captions[key]) {
      captionEl.textContent = captions[key];
    }
  }

  dockButtons.forEach((btn, idx) => {
    btn.addEventListener("click", () => activateShot(btn.dataset.shot || "columns"));
    btn.addEventListener("keydown", (e) => {
      let next = null;
      if (e.key === "ArrowRight") next = dockButtons[(idx + 1) % dockButtons.length];
      else if (e.key === "ArrowLeft") next = dockButtons[(idx - 1 + dockButtons.length) % dockButtons.length];
      else if (e.key === "Home") next = dockButtons[0];
      else if (e.key === "End") next = dockButtons[dockButtons.length - 1];
      if (next) {
        e.preventDefault();
        activateShot(next.dataset.shot || "columns", true);
      }
    });
  });

  // Subtle hardware tilt & studio specular highlight on desktop fine pointers only
  const showcaseShell = document.getElementById("showcase-shell");
  const showcaseCard = document.getElementById("showcase-card");
  const showcaseSpecular = document.getElementById("showcase-specular");
  const finePointer = window.matchMedia("(hover: hover) and (pointer: fine)").matches;
  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;

  if (showcaseShell && showcaseCard && finePointer && !reducedMotion) {
    let rafId = null;
    let targetRX = 0;
    let targetRY = 0;
    let targetLX = 50;
    let targetLY = 20;

    function renderTilt() {
      rafId = null;
      showcaseCard.style.transform = `rotateX(${targetRX.toFixed(2)}deg) rotateY(${targetRY.toFixed(2)}deg)`;
      if (showcaseSpecular) {
        showcaseSpecular.style.setProperty("--lx", `${targetLX.toFixed(1)}%`);
        showcaseSpecular.style.setProperty("--ly", `${targetLY.toFixed(1)}%`);
      }
    }

    showcaseShell.addEventListener("pointermove", (e) => {
      const rect = showcaseShell.getBoundingClientRect();
      const nx = (e.clientX - rect.left) / rect.width - 0.5;
      const ny = (e.clientY - rect.top) / rect.height - 0.5;
      targetRY = nx * 4.5;
      targetRX = -ny * 3.5;
      targetLX = (nx + 0.5) * 100;
      targetLY = (ny + 0.5) * 100;
      if (!rafId) rafId = window.requestAnimationFrame(renderTilt);
    });

    showcaseShell.addEventListener("pointerleave", () => {
      targetRX = 0;
      targetRY = 0;
      targetLX = 50;
      targetLY = 18;
      if (!rafId) rafId = window.requestAnimationFrame(renderTilt);
    });
  }

  // ============================================================
  // 2. BELOW-THE-FOLD PHYSICAL FOLDER TAB SHOWCASE & DEMOS
  // ============================================================
  const tabs = Array.from(document.querySelectorAll('.phys-tab[role="tab"]'));
  const panels = Array.from(document.querySelectorAll('.tab-panel[role="tabpanel"]'));

  function activateTab(tab, focusTab = false) {
    const targetId = tab.getAttribute("aria-controls");
    tabs.forEach((t) => {
      const isSelected = t === tab;
      t.setAttribute("aria-selected", String(isSelected));
      t.tabIndex = isSelected ? 0 : -1;
    });
    panels.forEach((p) => {
      p.hidden = p.id !== targetId;
    });
    if (focusTab) tab.focus();
  }

  tabs.forEach((tab, idx) => {
    tab.addEventListener("click", () => activateTab(tab));
    tab.addEventListener("keydown", (e) => {
      if (e.key === "ArrowRight") {
        e.preventDefault();
        activateTab(tabs[(idx + 1) % tabs.length], true);
      } else if (e.key === "ArrowLeft") {
        e.preventDefault();
        activateTab(tabs[(idx - 1 + tabs.length) % tabs.length], true);
      } else if (e.key === "Home") {
        e.preventDefault();
        activateTab(tabs[0], true);
      } else if (e.key === "End") {
        e.preventDefault();
        activateTab(tabs[tabs.length - 1], true);
      }
    });
  });

  const swatchChips = Array.from(document.querySelectorAll(".swatch-chip[data-copy]"));
  const swatchFeedback = document.getElementById("swatch-feedback");
  swatchChips.forEach((chip) => {
    chip.addEventListener("click", async () => {
      const hex = chip.getAttribute("data-copy") || "";
      try {
        await navigator.clipboard.writeText(hex);
        if (swatchFeedback) swatchFeedback.textContent = `Copied ${hex} to clipboard.`;
      } catch {
        if (swatchFeedback) swatchFeedback.textContent = `Selected ${hex}.`;
      }
    });
  });

  // Interactive Quick Look Formatted / Raw & Edit / Save demo card
  const qlDemo = document.getElementById("ql-demo");
  if (qlDemo) {
    const qlModeBtns = Array.from(qlDemo.querySelectorAll("[data-ql-mode]"));
    const qlFormatted = document.getElementById("ql-demo-formatted");
    const qlRaw = document.getElementById("ql-demo-raw");
    const qlToolbar = document.getElementById("ql-demo-toolbar");
    const qlMeta = document.getElementById("ql-demo-meta");
    const qlCopy = document.getElementById("ql-demo-copy");
    const qlEdit = document.getElementById("ql-demo-edit");
    let qlMode = "formatted";
    let qlEditing = false;

    function syncQLDemo() {
      qlModeBtns.forEach((b) => b.classList.toggle("is-on", b.dataset.qlMode === qlMode));
      if (qlFormatted) qlFormatted.hidden = qlMode !== "formatted";
      if (qlRaw) qlRaw.hidden = qlMode !== "raw";
      if (qlToolbar) qlToolbar.hidden = !(qlEditing && qlMode === "formatted");
      if (qlEdit) {
        qlEdit.textContent = qlEditing ? "Save" : "Edit";
        qlEdit.classList.toggle("is-saving", qlEditing);
      }
      if (qlMeta) {
        qlMeta.textContent = qlEditing ? "Editing · Markdown · 184 bytes" : "Markdown · 184 bytes";
      }
    }

    qlModeBtns.forEach((btn) => {
      btn.addEventListener("click", () => {
        qlMode = btn.dataset.qlMode || "formatted";
        syncQLDemo();
      });
    });

    qlEdit?.addEventListener("click", () => {
      qlEditing = !qlEditing;
      syncQLDemo();
      if (!qlEditing && qlMeta) {
        qlMeta.textContent = "Saved · Markdown · 184 bytes";
        window.setTimeout(() => {
          if (!qlEditing && qlMeta) qlMeta.textContent = "Markdown · 184 bytes";
        }, 1400);
      }
    });

    qlCopy?.addEventListener("click", async () => {
      const text = qlRaw?.textContent || "";
      try {
        await navigator.clipboard.writeText(text);
      } catch { /* ignore clipboard permission errors */ }
      qlCopy.textContent = "Copied";
      window.setTimeout(() => { qlCopy.textContent = "Copy"; }, 1200);
    });
  }
});
