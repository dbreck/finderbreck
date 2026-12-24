document.addEventListener("DOMContentLoaded", () => {
  // ============================================================
  // 1. BELOW-THE-FOLD PHYSICAL FOLDER TAB SHOWCASE & SWATCH COPY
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

  // ============================================================
  // 2. INTERACTIVE HERO STAGE (DIRECT A -> B, NORMAL SCROLL)
  // ============================================================
  const stageFrame = document.getElementById("stage-frame");
  const rig = document.getElementById("monolith-rig");
  const stagePills = Array.from(document.querySelectorAll('#stage-switcher .stage-pill[role="tab"]'));
  if (!rig || !stageFrame || stagePills.length === 0) return;

  const titlebar = document.querySelector(".mac-titlebar");
  const statusbar = document.querySelector(".mac-statusbar");
  const tabsLayer = document.getElementById("layer-tabs");
  const sidebarLayer = document.getElementById("layer-sidebar");
  const centerLayer = document.getElementById("layer-center");
  const inspectorLayer = document.getElementById("layer-inspector");
  const terminalLayer = document.getElementById("layer-terminal");
  const paletteLayer = document.getElementById("layer-palette");
  const quicklookLayer = document.getElementById("layer-quicklook");
  const specular = document.getElementById("chassis-specular");
  const voidGlow = document.getElementById("void-glow");
  const swatches = Array.from(document.querySelectorAll("#insp-swatches .insp-swatch"));

  const viewCols = document.getElementById("view-columns");
  const viewList = document.getElementById("view-list");
  const viewDual = document.getElementById("view-dual");
  const tbViewLabel = document.getElementById("tb-view-label");
  const rockerBtns = Array.from(document.querySelectorAll("#view-rocker span"));
  const liveModeBtns = Array.from(document.querySelectorAll("#live-mode-strip button"));
  const liveModeStrip = document.getElementById("live-mode-strip");

  const captionEyebrow = document.getElementById("stage-eyebrow");
  const captionHeading = document.getElementById("stage-heading");
  const captionBody = document.getElementById("stage-body");
  const captionChips = document.getElementById("stage-chips");

  const stageCopy = {
    overview: {
      eyebrow: "Native macOS Architecture",
      heading: "Everything in reach, nothing in your way.",
      body: "Physical folder tabs, collapsible favorite groups, selectable Quick Look with inline Markdown editing, an embedded zsh terminal, and a zero-flicker Media Inspector.",
      chips: ["SwiftUI & AppKit", "6 ms Selection", "Default File Browser"]
    },
    favorites: {
      eyebrow: "Favorites & Groups",
      heading: "Every client folder, one click away.",
      body: "Build collapsible groups with a curated icon and emoji catalog, custom color dots, symlink-safe folder navigation, or import your Path Finder sidebar in one click.",
      chips: ["Icon & Emoji Catalog", "Linked Folders", "Path Finder Import"]
    },
    tabs: {
      eyebrow: "Physical Tabs & Breadcrumbs",
      heading: "Real folder tabs that merge into your path.",
      body: "Anodized tabs with concave fillets flow straight into the breadcrumb deck. Click any chevron to jump to sibling folders, or press ⇧⌘G to edit paths inline.",
      chips: ["Tactile Chrome", "Sibling Chevrons", "⇧⌘G Path Edit"]
    },
    views: {
      eyebrow: "Adaptive Views",
      heading: "Columns, List, and Dual Pane on demand.",
      body: "Native AppKit views select in 6 ms on 4,000+ files. Expand folders inline in List View across 20 sortable columns, zoom the UI with ⌘J, and split Dual Pane side-by-side or stacked.",
      chips: []
    },
    quicklook: {
      eyebrow: "Quick Look & Inline Editor",
      heading: "Preview, copy, and edit right from Spacebar.",
      body: "Select clean plain text, search with ⌘F, toggle Formatted and Raw Markdown, or click Edit to reveal the live-styled Markdown toolbar and save with ⌘S.",
      chips: ["Formatted / Raw", "Live Markdown Bar", "Guarded ⌘S Save"]
    },
    terminal: {
      eyebrow: "Terminal & Command Palette",
      heading: "zsh where you are. ⌘K to anywhere.",
      body: "Open a real embedded shell that starts in your current folder and only follows navigation when idle. Tap ⌘K to fuzzy-jump across favorites, recent folders, and commands.",
      chips: ["⌥⌘J Shell Shelf", "⌘K Command Palette", "Idle-Safe Follow"]
    },
    inspector: {
      eyebrow: "Media & Design Inspector",
      heading: "Swatches, specs, and WebP built right in.",
      body: "Preview images, SVGs, fonts, and source files over a real transparency checkerboard. Click any extracted palette swatch to copy #HEX, or batch export WebP and AVIF in place.",
      chips: ["Click to Copy #HEX", "WebP · AVIF · HEIC", "SVG & Font Preview"]
    }
  };

  let activeStage = "overview";
  let activeViewMode = "columns";
  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const hasGSAP = typeof window.gsap !== "undefined";

  function desktopScale() {
    if (window.innerWidth <= 1024) return 1;
    const w = stageFrame.clientWidth || 1000;
    return Math.min(0.64, Math.max(0.46, (w - 28) / 1470));
  }

  function setViewMode(mode, instant = false) {
    activeViewMode = mode;
    rockerBtns.forEach((b) => b.classList.toggle("is-on", b.dataset.mode === mode));
    liveModeBtns.forEach((c) => c.classList.toggle("is-on", c.dataset.mode === mode));
    if (tbViewLabel) {
      tbViewLabel.textContent = mode === "columns" ? "Columns" : mode === "list" ? "List" : "Dual Pane";
    }

    const panes = { columns: viewCols, list: viewList, dual: viewDual };
    const dur = instant || reducedMotion ? 0 : 0.24;

    Object.entries(panes).forEach(([key, el]) => {
      if (!el) return;
      const isTarget = key === mode;
      el.setAttribute("aria-hidden", String(!isTarget));
      if (hasGSAP) {
        window.gsap.to(el, {
          autoAlpha: isTarget ? 1 : 0,
          scale: isTarget ? 1 : 0.985,
          y: isTarget ? 0 : 8,
          duration: dur,
          ease: "power2.out",
          overwrite: "auto"
        });
      } else {
        el.style.opacity = isTarget ? "1" : "0";
        el.style.visibility = isTarget ? "visible" : "hidden";
      }
    });
  }

  function updateCaption(key) {
    const info = stageCopy[key] || stageCopy.overview;
    if (captionEyebrow) captionEyebrow.textContent = info.eyebrow;
    if (captionHeading) captionHeading.textContent = info.heading;
    if (captionBody) captionBody.textContent = info.body;
    if (captionChips && liveModeStrip) {
      const showViewModes = key === "views";
      captionChips.hidden = showViewModes;
      liveModeStrip.hidden = !showViewModes;
      if (!showViewModes) {
        captionChips.innerHTML = info.chips.map((c) => `<span>${c}</span>`).join("");
      }
    }
  }

  function applyStage(key, instant = false) {
    activeStage = key;
    rig.setAttribute("data-focus", key);
    stagePills.forEach((pill) => {
      const selected = pill.dataset.stage === key;
      pill.setAttribute("aria-selected", String(selected));
      pill.tabIndex = selected ? 0 : -1;
    });
    updateCaption(key);

    // Keep mobile layout flat and calm without 3D transforms
    if (window.innerWidth <= 1024 || !hasGSAP) {
      if (key === "views") setViewMode(activeViewMode, true);
      return;
    }

    const { gsap } = window;
    const s = desktopScale();
    const d = instant || reducedMotion ? 0 : 0.42;
    const ease = "power3.out";

    const poses = {
      overview:  { rotationX: 3.5, rotationY: 0,   x: 0,   y: 0,   scale: s,        glowX: 0,   specX: 0,   specOp: 0.55 },
      favorites: { rotationX: 3,   rotationY: 9,   x: 18,  y: 0,   scale: s * 1.03, glowX: -14, specX: 22,  specOp: 0.72 },
      tabs:      { rotationX: 6.5, rotationY: -5,  x: 0,   y: 12,  scale: s * 1.03, glowX: 8,   specX: -16, specOp: 0.68 },
      views:     { rotationX: 2.5, rotationY: -4,  x: 0,   y: 0,   scale: s * 1.03, glowX: 6,   specX: 10,  specOp: 0.62 },
      quicklook: { rotationX: 2.5, rotationY: 2.5, x: 0,   y: 0,   scale: s * 1.01, glowX: 0,   specX: 8,   specOp: 0.5  },
      terminal:  { rotationX: 4.5, rotationY: 6.5, x: -6,  y: -6,  scale: s * 1.01, glowX: -10, specX: 18,  specOp: 0.66 },
      inspector: { rotationX: 3,   rotationY: -9,  x: -18, y: 0,   scale: s * 1.03, glowX: 14,  specX: -22, specOp: 0.72 }
    };

    const pose = poses[key] || poses.overview;

    gsap.to(rig, {
      rotationX: pose.rotationX,
      rotationY: pose.rotationY,
      rotationZ: 0,
      x: pose.x,
      y: pose.y,
      scale: pose.scale,
      transformPerspective: 2200,
      duration: d,
      ease,
      overwrite: "auto"
    });

    if (voidGlow) {
      gsap.to(voidGlow, { xPercent: pose.glowX, duration: d, ease, overwrite: "auto" });
    }
    if (specular) {
      gsap.to(specular, { xPercent: pose.specX, opacity: pose.specOp, duration: d, ease, overwrite: "auto" });
    }

    const dim = key === "overview" ? 1 : 0.34;
    const chromeDim = key === "overview" ? 1 : key === "views" ? 0.72 : 0.36;

    gsap.to([titlebar, statusbar], { opacity: chromeDim, duration: d, ease, overwrite: "auto" });

    gsap.to(sidebarLayer, {
      opacity: key === "favorites" ? 1 : dim,
      z: key === "favorites" ? 78 : 0,
      scale: key === "favorites" ? 1.04 : 1,
      "--spot": key === "favorites" ? 1 : 0,
      duration: d,
      ease,
      overwrite: "auto"
    });

    gsap.to(tabsLayer, {
      opacity: key === "tabs" ? 1 : key === "views" ? 0.78 : dim,
      z: key === "tabs" ? 72 : 0,
      y: key === "tabs" ? -8 : 0,
      scale: key === "tabs" ? 1.03 : 1,
      "--spot": key === "tabs" ? 1 : 0,
      duration: d,
      ease,
      overwrite: "auto"
    });

    gsap.to(centerLayer, {
      opacity: key === "views" ? 1 : dim,
      z: key === "views" ? 56 : 0,
      "--spot": key === "views" ? 1 : 0,
      duration: d,
      ease,
      overwrite: "auto"
    });

    gsap.to(inspectorLayer, {
      opacity: key === "inspector" ? 1 : dim,
      z: key === "inspector" ? 78 : 0,
      scale: key === "inspector" ? 1.04 : 1,
      "--spot": key === "inspector" ? 1 : 0,
      duration: d,
      ease,
      overwrite: "auto"
    });

    gsap.to(swatches, {
      z: key === "inspector" ? (i) => 28 + i * 14 : 0,
      y: key === "inspector" ? (i) => -2 - i * 1.2 : 0,
      duration: d,
      stagger: key === "inspector" && d > 0 ? 0.03 : 0,
      ease,
      overwrite: "auto"
    });

    const showTerminal = key === "terminal";
    if (terminalLayer) {
      terminalLayer.setAttribute("aria-hidden", String(!showTerminal));
      gsap.to(terminalLayer, {
        autoAlpha: showTerminal ? 1 : 0,
        y: showTerminal ? 0 : 48,
        z: showTerminal ? 96 : 0,
        scale: showTerminal ? 1 : 0.97,
        duration: d,
        ease,
        overwrite: "auto"
      });
    }
    if (paletteLayer) {
      paletteLayer.setAttribute("aria-hidden", String(!showTerminal));
      gsap.to(paletteLayer, {
        autoAlpha: showTerminal ? 1 : 0,
        y: showTerminal ? -10 : -30,
        z: showTerminal ? 160 : 210,
        scale: showTerminal ? 1.04 : 0.95,
        duration: d,
        ease,
        overwrite: "auto"
      });
    }

    const showQL = key === "quicklook";
    if (quicklookLayer) {
      quicklookLayer.setAttribute("aria-hidden", String(!showQL));
      gsap.to(quicklookLayer, {
        autoAlpha: showQL ? 1 : 0,
        y: showQL ? 0 : 18,
        z: showQL ? 150 : 60,
        scale: showQL ? 1 : 0.95,
        duration: d,
        ease,
        overwrite: "auto"
      });
    }
  }

  // Switcher click & keyboard navigation
  stagePills.forEach((pill, idx) => {
    pill.addEventListener("click", () => {
      const target = pill.dataset.stage || "overview";
      applyStage(target);
    });
    pill.addEventListener("keydown", (e) => {
      let next = null;
      if (e.key === "ArrowRight") next = stagePills[(idx + 1) % stagePills.length];
      else if (e.key === "ArrowLeft") next = stagePills[(idx - 1 + stagePills.length) % stagePills.length];
      else if (e.key === "Home") next = stagePills[0];
      else if (e.key === "End") next = stagePills[stagePills.length - 1];
      if (next) {
        e.preventDefault();
        next.focus();
        applyStage(next.dataset.stage || "overview");
      }
    });
  });

  // Live view mode controls (both caption buttons and in-window rocker)
  liveModeBtns.forEach((btn) => {
    btn.addEventListener("click", () => {
      const mode = btn.dataset.mode || "columns";
      setViewMode(mode);
    });
  });

  rockerBtns.forEach((span) => {
    span.addEventListener("click", () => {
      const mode = span.dataset.mode || "columns";
      if (activeStage !== "views") applyStage("views");
      setViewMode(mode);
    });
  });

  // Initialize cleanly without any scroll pin or hijack
  setViewMode("columns", true);
  applyStage("overview", true);

  let resizeTimer = null;
  window.addEventListener("resize", () => {
    window.clearTimeout(resizeTimer);
    resizeTimer = window.setTimeout(() => applyStage(activeStage, true), 120);
  });
});
