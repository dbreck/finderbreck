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
    const swatches = Array.from(document.querySelectorAll("#insp-swatches .insp-swatch"));

    const viewCols = document.getElementById("view-columns");
    const viewList = document.getElementById("view-list");
    const viewDual = document.getElementById("view-dual");
    const tbViewLabel = document.getElementById("tb-view-label");
    const rockerBtns = Array.from(document.querySelectorAll("#view-rocker span"));
    const liveModeChips = Array.from(document.querySelectorAll("#live-mode-strip span"));
    const featureCards = Array.from(document.querySelectorAll(".feature-card"));

    let currentView = "columns";
    let currentAct = 0;
    let inRevealStage = true;

    const actFocusMap = ["all", "sidebar", "tabs", "views", "terminal", "inspector"];

    function setViewMode(mode) {
      if (mode === currentView) return;
      currentView = mode;
      viewCols?.classList.toggle("is-visible", mode === "columns");
      viewList?.classList.toggle("is-visible", mode === "list");
      viewDual?.classList.toggle("is-visible", mode === "dual");
      rockerBtns.forEach((b) => b.classList.toggle("is-on", b.dataset.mode === mode));
      liveModeChips.forEach((c) => c.classList.toggle("is-on", c.dataset.mode === mode));
      if (tbViewLabel) {
        tbViewLabel.textContent = mode === "columns" ? "Columns" : mode === "list" ? "List" : "Dual Pane";
      }
    }

    function setAct(index) {
      if (index === currentAct) return;
      currentAct = index;
      rig?.setAttribute("data-focus", actFocusMap[index] || "all");
      featureCards.forEach((el) => {
        const actNum = Number(el.getAttribute("data-act"));
        el.classList.toggle("is-active", actNum === index);
      });
      if (inRevealStage) setActiveRail(`act:${index}`);
    }

    // Initial Hero Opening Pose (Frameless tilted hardware rising below opening headline)
    gsap.set(rig, {
      rotationX: 28,
      rotationY: -12,
      rotationZ: -2,
      xPercent: 0,
      y: 195,
      scale: 0.94,
      transformPerspective: 2200
    });
    gsap.set(terminalLayer, { y: 72, z: 0, opacity: 0 });
    gsap.set(paletteLayer, { z: 220, y: -26, scale: 0.92, opacity: 0 });

    const master = gsap.timeline({
      defaults: { ease: "power1.inOut" },
      scrollTrigger: {
        trigger: "#stage-reveal",
        start: "top top",
        end: "+=5600",
        pin: ".reveal-viewport",
        scrub: 0.9,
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

          if (p < 0.11) setAct(0);
          else if (p < 0.29) setAct(1);
          else if (p < 0.47) setAct(2);
          else if (p < 0.66) setAct(3);
          else if (p < 0.83) setAct(4);
          else setAct(5);

          // Live view switching inside Act 3 (Views & Dual Pane)
          if (p < 0.51) setViewMode("columns");
          else if (p < 0.585) setViewMode("list");
          else if (p < 0.68) setViewMode("dual");
          else setViewMode("columns");
        }
      }
    });

    // ========================================================
    // ACT 0 -> 1 (0.0 -> 1.15): Hero lifts away -> Zoom LEFT into Favorites Sidebar (Copy RIGHT)
    // ========================================================
    master
      .to(openingTitle, { y: -96, autoAlpha: 0, duration: 0.55, ease: "power2.in" }, 0)
      .to(rig, {
        rotationX: 7,
        rotationY: 20,
        rotationZ: 0,
        xPercent: -17,
        y: 8,
        scale: 0.86,
        duration: 1.0
      }, 0.2)
      .to(sidebarLayer, { x: 14, z: 92, scale: 1.08, duration: 0.85 }, 0.45)
      .to(voidGlow, { xPercent: -18, scale: 1.12, opacity: 1, duration: 0.9 }, 0.3)
      .to(specular, { xPercent: 25, opacity: 0.8, duration: 0.9 }, 0.3)

      // Hold Act 1 briefly for effortless reading
      .to({}, { duration: 0.55 }, 1.3)

      // ========================================================
      // ACT 2 (1.85 -> 3.0): Sweep RIGHT & Zoom into Physical Tabs + Breadcrumbs (Copy LEFT)
      // ========================================================
      .to(sidebarLayer, { x: 0, z: 0, scale: 1, duration: 0.6 }, 1.85)
      .to(rig, {
        rotationX: 14,
        rotationY: -16,
        xPercent: 16,
        y: 36,
        scale: 0.86,
        duration: 0.95
      }, 1.9)
      .to(tabsLayer, { y: -16, z: 96, scale: 1.05, duration: 0.8 }, 2.15)
      .to(voidGlow, { xPercent: 18, yPercent: -10, duration: 0.9 }, 1.9)
      .to(specular, { xPercent: -18, opacity: 0.65, duration: 0.9 }, 1.9)

      // Hold Act 2
      .to({}, { duration: 0.55 }, 2.95)

      // ========================================================
      // ACT 3 (3.5 -> 5.0): Adaptive Views on RIGHT (Columns -> List -> Dual Pane) (Copy LEFT)
      // ========================================================
      .to(tabsLayer, { y: 0, z: 0, scale: 1, duration: 0.55 }, 3.5)
      .to(rig, {
        rotationX: 5,
        rotationY: -11,
        xPercent: 17,
        y: 4,
        scale: 0.84,
        duration: 0.8
      }, 3.55)
      .to(centerLayer, { z: 46, duration: 0.7 }, 3.75)
      // Gentle cinematic drift while Columns -> List -> Dual Pane morphs
      .to(rig, { rotationY: -7, rotationX: 3, scale: 0.86, duration: 1.1 }, 4.25)

      // ========================================================
      // ACT 4 (5.35 -> 6.6): Sweep LEFT -> Terminal Shelf + Floating ⌘K Palette (Copy RIGHT)
      // ========================================================
      .to(centerLayer, { z: 0, duration: 0.5 }, 5.35)
      .to(rig, {
        rotationX: 11,
        rotationY: 15,
        xPercent: -17,
        y: -14,
        scale: 0.83,
        duration: 0.85
      }, 5.4)
      .to(voidGlow, { xPercent: -18, yPercent: 6, duration: 0.85 }, 5.4)
      .to(terminalLayer, { y: 0, z: 74, opacity: 1, duration: 0.65 }, 5.65)
      .to(paletteLayer, { z: 155, y: 0, scale: 1, opacity: 1, duration: 0.65 }, 5.9)

      // Hold Act 4
      .to({}, { duration: 0.55 }, 6.55)

      // ========================================================
      // ACT 5 (7.1 -> 8.4): Sweep RIGHT -> Media & Design Inspector + 3D Pop-Out Swatches (Copy LEFT)
      // ========================================================
      .to(paletteLayer, { z: 220, y: -24, opacity: 0, duration: 0.45 }, 7.1)
      .to(terminalLayer, { y: 68, z: 0, opacity: 0, duration: 0.45 }, 7.1)
      .to(rig, {
        rotationX: 6,
        rotationY: -22,
        xPercent: 11,
        y: 6,
        scale: 0.88,
        duration: 0.9
      }, 7.25)
      .to(voidGlow, { xPercent: 18, yPercent: 0, duration: 0.9 }, 7.25)
      .to(inspectorLayer, { x: -16, z: 108, scale: 1.09, duration: 0.8 }, 7.45)
      .to(swatches, { z: (i) => 40 + i * 14, y: (i) => -3 - i * 1.5, stagger: 0.05, duration: 0.65 }, 7.65)

      // Hold Act 5 cleanly before unpinning smoothly into Built-In Tools below
      .to({}, { duration: 0.6 }, 8.3);

    // Clickable right-edge glowing rail nodes (scroll to act OR jump straight below the fold!)
    const actProgressTargets = [0.0, 0.20, 0.38, 0.56, 0.75, 0.94];
    railNodes.forEach((node) => {
      node.addEventListener("click", () => {
        const target = node.getAttribute("data-rail") || "";
        if (target.startsWith("act:")) {
          const idx = Number(target.split(":")[1]);
          const st = master.scrollTrigger;
          if (!st || Number.isNaN(idx)) return;
          const scrollTarget = st.start + (st.end - st.start) * (actProgressTargets[idx] ?? 0);
          window.scrollTo({ top: scrollTarget, behavior: "smooth" });
        } else if (target.startsWith("section:")) {
          const id = target.split(":")[1];
          const el = document.getElementById(id);
          if (el) el.scrollIntoView({ behavior: "smooth", block: "start" });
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
