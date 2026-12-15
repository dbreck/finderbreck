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

  // ============================================================
  // 2. GSAP 3D FEATURE STORYTELLING STAGE & RIGHT-EDGE ICON RAIL
  // ============================================================
  if (typeof window.gsap === "undefined" || typeof window.ScrollTrigger === "undefined") return;

  const { gsap, ScrollTrigger } = window;
  gsap.registerPlugin(ScrollTrigger);

  const railNodes = Array.from(document.querySelectorAll(".rail-node[data-rail]"));
  function setActiveRail(key) {
    railNodes.forEach((node) => {
      node.classList.toggle("is-active", node.getAttribute("data-rail") === key);
    });
  }

  const mm = gsap.matchMedia();

  mm.add("(min-width: 1025px) and (prefers-reduced-motion: no-preference)", () => {
    const rig = document.getElementById("monolith-rig");
    const openingTitle = document.getElementById("opening-title");
    const tabsLayer = document.getElementById("layer-tabs");
    const sidebarLayer = document.getElementById("layer-sidebar");
    const centerLayer = document.getElementById("layer-center");
    const inspectorLayer = document.getElementById("layer-inspector");
    const terminalLayer = document.getElementById("layer-terminal");
    const paletteLayer = document.getElementById("layer-palette");
    const specular = document.getElementById("chassis-specular");
    const voidGlow = document.getElementById("void-glow");
    const scrimLeft = document.getElementById("copy-scrim-left");
    const scrimRight = document.getElementById("copy-scrim-right");
    const swatches = Array.from(document.querySelectorAll("#insp-swatches .insp-swatch"));

    const viewCols = document.getElementById("view-columns");
    const viewList = document.getElementById("view-list");
    const viewDual = document.getElementById("view-dual");
    const tbViewLabel = document.getElementById("tb-view-label");
    const rockerBtns = Array.from(document.querySelectorAll("#view-rocker span"));
    const liveModeBtns = Array.from(document.querySelectorAll("#live-mode-strip button"));
    const featureCards = Array.from(document.querySelectorAll(".feature-card"));

    let currentView = "columns";
    let currentAct = 0;
    let inRevealStage = true;

    const actFocusMap = ["all", "sidebar", "tabs", "views", "terminal", "inspector"];
    // Which side carries the editorial copy for each act (used to activate the subtle directional scrim)
    const actCopySide = ["none", "right", "left", "left", "right", "left"];

    function setViewMode(mode) {
      if (mode === currentView) return;
      currentView = mode;
      viewCols?.classList.toggle("is-visible", mode === "columns");
      viewList?.classList.toggle("is-visible", mode === "list");
      viewDual?.classList.toggle("is-visible", mode === "dual");
      rockerBtns.forEach((b) => b.classList.toggle("is-on", b.dataset.mode === mode));
      liveModeBtns.forEach((c) => c.classList.toggle("is-on", c.dataset.mode === mode));
      if (tbViewLabel) {
        tbViewLabel.textContent = mode === "columns" ? "Columns" : mode === "list" ? "List" : "Dual Pane";
      }
    }

    function setAct(index) {
      if (index === currentAct) return;
      currentAct = index;
      rig?.setAttribute("data-focus", actFocusMap[index] || "all");
      const side = actCopySide[index] || "none";
      scrimLeft?.classList.toggle("is-active", side === "left");
      scrimRight?.classList.toggle("is-active", side === "right");
      featureCards.forEach((el) => {
        const actNum = Number(el.getAttribute("data-act"));
        el.classList.toggle("is-active", actNum === index);
      });
      if (inRevealStage) setActiveRail(`act:${index}`);
    }

    // Symmetrical, grounded Apple-keynote hero opening (clean breathing room below opening title)
    gsap.set(rig, {
      rotationX: 12,
      rotationY: 0,
      rotationZ: 0,
      xPercent: 0,
      y: 235,
      scale: 0.90,
      transformPerspective: 2200
    });
    gsap.set(terminalLayer, { y: 76, z: 0, scale: 0.96, opacity: 0 });
    gsap.set(paletteLayer, { z: 230, y: -28, scale: 0.92, opacity: 0 });

    const master = gsap.timeline({
      defaults: { ease: "power1.inOut" },
      scrollTrigger: {
        trigger: "#stage-reveal",
        start: "top top",
        end: "+=8400",
        pin: ".reveal-viewport",
        scrub: 0.85,
        anticipatePin: 1,
        onEnter: () => {
          inRevealStage = true;
          setActiveRail(`act:${currentAct}`);
        },
        onEnterBack: () => {
          inRevealStage = true;
          setActiveRail(`act:${currentAct}`);
        },
        onLeave: () => {
          inRevealStage = false;
        },
        onUpdate: (self) => {
          const p = self.progress;

          // Act boundaries (Adaptive Views gets a huge 32% runway!)
          if (p < 0.08) setAct(0);
          else if (p < 0.23) setAct(1);
          else if (p < 0.38) setAct(2);
          else if (p < 0.70) setAct(3);
          else if (p < 0.84) setAct(4);
          else setAct(5);

          // Generous Adaptive Views pacing: Zoom into Columns -> Switch & Hold List -> Switch & Hold Dual Pane
          if (p < 0.49) setViewMode("columns");
          else if (p < 0.60) setViewMode("list");
          else if (p < 0.71) setViewMode("dual");
          else setViewMode("columns");
        }
      }
    });

    // Total timeline duration = 12.0 units (maps linearly to 8400px scroll -> 700px per unit!)
    master
      // ========================================================
      // ACT 0 -> 1 (0.0 -> 2.75): Hero lifts -> MACRO ZOOM into Favorites Sidebar (Copy RIGHT)
      // ========================================================
      .to(openingTitle, { y: -100, autoAlpha: 0, duration: 0.6, ease: "power2.in" }, 0)
      .to(rig, {
        rotationX: 5,
        rotationY: 22,
        rotationZ: 0,
        xPercent: 8,
        y: 0,
        scale: 1.30,
        duration: 1.2
      }, 0.2)
      .to(sidebarLayer, { x: -18, z: 145, scale: 1.18, duration: 1.0 }, 0.45)
      .to(voidGlow, { xPercent: -20, scale: 1.2, opacity: 1, duration: 1.0 }, 0.3)
      .to(specular, { xPercent: 25, opacity: 0.8, duration: 1.0 }, 0.3)
      // Comfortable hold in Act 1
      .to({}, { duration: 1.1 }, 1.55)

      // ========================================================
      // ACT 2 (2.65 -> 4.55): MACRO ZOOM into Physical Tabs & Breadcrumbs (Copy LEFT)
      // ========================================================
      .to(sidebarLayer, { x: 0, z: 0, scale: 1, duration: 0.6 }, 2.65)
      .to(rig, {
        rotationX: 14,
        rotationY: -15,
        xPercent: 42,
        y: 225,
        scale: 1.38,
        duration: 1.0
      }, 2.7)
      .to(tabsLayer, { y: -14, z: 130, scale: 1.10, duration: 0.85 }, 2.95)
      .to(voidGlow, { xPercent: 20, yPercent: -12, duration: 0.9 }, 2.75)
      .to(specular, { xPercent: -18, opacity: 0.65, duration: 0.9 }, 2.75)
      // Comfortable hold in Act 2
      .to({}, { duration: 0.85 }, 3.7)

      // ========================================================
      // ACT 3 (4.55 -> 8.40): LONG ADAPTIVE VIEWS SHOWCASE (Copy LEFT)
      // Phase 3A (4.55 -> 5.88): Approach & zoom right into Miller Columns!
      // Phase 3B (5.88 -> 7.20): Switch to Custom List View at peak macro zoom + slow cinematic drift!
      // Phase 3C (7.20 -> 8.40): Switch to Dual Pane & widen slightly so both panes read cleanly!
      // ========================================================
      .to(tabsLayer, { y: 0, z: 0, scale: 1, duration: 0.55 }, 4.55)
      .to(rig, {
        rotationX: 6,
        rotationY: -12,
        xPercent: 18,
        y: 16,
        scale: 1.08,
        duration: 0.65
      }, 4.55)
      // Zoom IN while holding Columns (the scroll buildup before the first switch!)
      .to(rig, {
        rotationX: 3,
        rotationY: -8,
        xPercent: 19,
        y: 12,
        scale: 1.32,
        duration: 0.85
      }, 5.1)
      .to(centerLayer, { z: 82, duration: 0.8 }, 5.1)
      // Peak macro drift during List View (5.88 -> 7.20)
      .to(rig, {
        rotationX: 2,
        rotationY: -4,
        scale: 1.36,
        duration: 1.2
      }, 5.95)
      // Smooth pull to frame Dual Pane (7.20 -> 8.40)
      .to(rig, {
        rotationX: 4,
        rotationY: -9,
        xPercent: 18,
        scale: 1.24,
        duration: 0.85
      }, 7.2)
      .to({}, { duration: 0.4 }, 8.0)

      // ========================================================
      // ACT 4 (8.40 -> 10.10): MACRO ZOOM LEFT -> Terminal Shelf & Floating ⌘K (Copy RIGHT)
      // ========================================================
      .to(centerLayer, { z: 0, duration: 0.5 }, 8.4)
      .to(rig, {
        rotationX: 9,
        rotationY: 13,
        xPercent: -4,
        y: -18,
        scale: 1.06,
        duration: 0.8
      }, 8.45)
      .to(voidGlow, { xPercent: -18, yPercent: 6, duration: 0.8 }, 8.45)
      .to(terminalLayer, { x: 24, y: 0, z: 96, scale: 1.0, opacity: 1, duration: 0.5 }, 8.55)
      .to(paletteLayer, { z: 175, y: -10, scale: 1.10, opacity: 1, duration: 0.45 }, 8.65)
      // Comfortable hold in Act 4
      .to({}, { duration: 0.9 }, 9.2)

      // ========================================================
      // ACT 5 (10.10 -> 12.0): MACRO ZOOM RIGHT -> Media & Design Inspector + 3D Swatches (Copy LEFT)
      // ========================================================
      .to(paletteLayer, { z: 230, y: -26, opacity: 0, duration: 0.4 }, 10.1)
      .to(terminalLayer, { x: 0, y: 74, z: 0, opacity: 0, duration: 0.4 }, 10.1)
      .to(rig, {
        rotationX: 5,
        rotationY: -21,
        xPercent: -14,
        y: -26,
        scale: 1.24,
        duration: 0.85
      }, 10.2)
      .to(voidGlow, { xPercent: 18, yPercent: 0, duration: 0.85 }, 10.2)
      .to(inspectorLayer, { x: 4, z: 132, scale: 1.13, duration: 0.75 }, 10.45)
      .to(swatches, { z: (i) => 46 + i * 16, y: (i) => -3 - i * 1.5, stagger: 0.05, duration: 0.65 }, 10.65)
      // Hold Act 5 cleanly before unpinning into Built-In Tools below
      .to({}, { duration: 0.7 }, 11.3);

    // Helper to jump smoothly to any normalized progress inside the pinned 3D stage
    function scrollToStageProgress(progress) {
      const st = master.scrollTrigger;
      if (!st) return;
      const scrollTarget = st.start + (st.end - st.start) * progress;
      window.scrollTo({ top: scrollTarget, behavior: "smooth" });
    }

    // Clickable right-edge glowing rail nodes
    const actProgressTargets = [0.0, 0.16, 0.31, 0.46, 0.78, 0.95];
    railNodes.forEach((node) => {
      node.addEventListener("click", () => {
        const target = node.getAttribute("data-rail") || "";
        if (target.startsWith("act:")) {
          const idx = Number(target.split(":")[1]);
          if (!Number.isNaN(idx)) scrollToStageProgress(actProgressTargets[idx] ?? 0);
        } else if (target.startsWith("section:")) {
          const id = target.split(":")[1];
          const el = document.getElementById(id);
          if (el) el.scrollIntoView({ behavior: "smooth", block: "start" });
        }
      });
    });

    // Clickable Adaptive Views mode pills jump right to Columns / List / Dual Pane beats!
    const modeTargets = { columns: 0.45, list: 0.55, dual: 0.66 };
    liveModeBtns.forEach((btn) => {
      btn.addEventListener("click", () => {
        const mode = btn.dataset.mode;
        if (mode && modeTargets[mode] !== undefined) {
          scrollToStageProgress(modeTargets[mode]);
        }
      });
    });

    // Track below-the-fold sections on the right-edge icon rail
    ScrollTrigger.create({
      trigger: "#tools",
      start: "top 55%",
      end: "bottom 40%",
      onEnter: () => setActiveRail("section:tools"),
      onEnterBack: () => setActiveRail("section:tools")
    });

    ScrollTrigger.create({
      trigger: "#download",
      start: "top 65%",
      onEnter: () => setActiveRail("section:download"),
      onEnterBack: () => setActiveRail("section:download")
    });

    // Subtle stat-tile entrance below the fold
    ScrollTrigger.batch(".stat-tile", {
      start: "top 88%",
      once: true,
      onEnter: (batch) => {
        gsap.fromTo(
          batch,
          { y: 24, opacity: 0.2 },
          { y: 0, opacity: 1, duration: 0.55, stagger: 0.08, ease: "power3.out", clearProps: "transform" }
        );
      }
    });
  });
});
