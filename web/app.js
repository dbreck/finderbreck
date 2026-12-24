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
  // 2. CONTINUOUS SILKY GSAP 3D FEATURE STAGE & GLOWING ICON RAIL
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
    const titlebar = document.querySelector(".mac-titlebar");
    const statusbar = document.querySelector(".mac-statusbar");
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

    const card1 = document.querySelector('.feature-card[data-act="1"]');
    const card2 = document.querySelector('.feature-card[data-act="2"]');
    const card3 = document.querySelector('.feature-card[data-act="3"]');
    const card4 = document.querySelector('.feature-card[data-act="4"]');
    const card5 = document.querySelector('.feature-card[data-act="5"]');
    const allCards = [card1, card2, card3, card4, card5].filter(Boolean);

    let currentViewLabel = "columns";
    let currentRailAct = 0;
    let inRevealStage = true;

    function syncViewBadges(mode) {
      if (mode === currentViewLabel) return;
      currentViewLabel = mode;
      rockerBtns.forEach((b) => b.classList.toggle("is-on", b.dataset.mode === mode));
      liveModeBtns.forEach((c) => c.classList.toggle("is-on", c.dataset.mode === mode));
      if (tbViewLabel) {
        tbViewLabel.textContent = mode === "columns" ? "Columns" : mode === "list" ? "List" : "Dual Pane";
      }
    }

    function syncRailAndPointer(actIdx) {
      if (actIdx !== currentRailAct) {
        currentRailAct = actIdx;
        if (inRevealStage) setActiveRail(`act:${actIdx}`);
        allCards.forEach((card) => {
          card.classList.toggle("is-interactive", Number(card.getAttribute("data-act")) === actIdx);
        });
      }
    }

    // ---- Initial clean GPU states (1.5x super-sampled rig scaled to 0.60..0.92 for native Retina sharpness) ----
    gsap.set(rig, {
      rotationX: 12,
      rotationY: 0,
      rotationZ: 0,
      xPercent: 0,
      y: 235,
      scale: 0.60,
      transformPerspective: 2200
    });
    gsap.set([tabsLayer, sidebarLayer, centerLayer, inspectorLayer], { "--spot": 0, opacity: 1 });
    gsap.set([titlebar, statusbar], { opacity: 1 });
    gsap.set([scrimLeft, scrimRight], { opacity: 0 });
    gsap.set(allCards, { yPercent: -50, y: 28, autoAlpha: 0 });
    gsap.set(terminalLayer, { x: 0, y: 114, z: 0, scale: 0.96, autoAlpha: 0 });
    gsap.set(paletteLayer, { z: 340, y: -38, scale: 0.92, autoAlpha: 0 });
    gsap.set(viewCols, { autoAlpha: 1, scale: 1, y: 0 });
    gsap.set([viewList, viewDual], { autoAlpha: 0, scale: 1.04, y: 20 });

    // Helpers for silky scrubbed editorial card entry/exit
    function cardEnter(card, at) {
      if (!card) return;
      const kids = card.querySelectorAll(".act-eyebrow, h2, p, .feature-chips, .live-mode-strip");
      master.fromTo(
        card,
        { yPercent: -50, y: 26, autoAlpha: 0 },
        { yPercent: -50, y: 0, autoAlpha: 1, duration: 0.55, ease: "power2.out" },
        at
      );
      master.fromTo(
        kids,
        { y: 12, opacity: 0 },
        { y: 0, opacity: 1, duration: 0.45, stagger: 0.055, ease: "power2.out" },
        at + 0.04
      );
    }

    function cardExit(card, at) {
      if (!card) return;
      master.to(
        card,
        { yPercent: -50, y: -18, autoAlpha: 0, duration: 0.42, ease: "power2.in" },
        at
      );
    }

    // Total timeline = 13.4 units across 8800px scroll (~656px per unit) with velvety scrub: 1.2
    const master = gsap.timeline({
      defaults: { ease: "sine.inOut" },
      scrollTrigger: {
        trigger: "#stage-reveal",
        start: "top top",
        end: "+=8800",
        pin: ".reveal-viewport",
        scrub: 1.2,
        anticipatePin: 1,
        onEnter: () => {
          inRevealStage = true;
          setActiveRail(`act:${currentRailAct}`);
        },
        onEnterBack: () => {
          inRevealStage = true;
          setActiveRail(`act:${currentRailAct}`);
        },
        onLeave: () => {
          inRevealStage = false;
        },
        onUpdate: (self) => {
          const t = self.progress * 13.4;

          // Sync glowing right-edge icon rail & pointer interactivity cleanly
          if (t < 0.75) syncRailAndPointer(0);
          else if (t < 2.85) syncRailAndPointer(1);
          else if (t < 4.95) syncRailAndPointer(2);
          else if (t < 8.65) syncRailAndPointer(3);
          else if (t < 10.5) syncRailAndPointer(4);
          else syncRailAndPointer(5);

          // Sync view rocker & left mode badges with exact GSAP crossfade midpoints
          if (t < 6.05) syncViewBadges("columns");
          else if (t < 7.42) syncViewBadges("list");
          else if (t < 8.75) syncViewBadges("dual");
          else syncViewBadges("columns");
        }
      }
    });

    // =========================================================================
    // ACT 0 -> 1 (0.0 -> 2.75): HERO TO MACRO SIDEBAR (Copy RIGHT)
    // =========================================================================
    master
      // Opening hero glides gently upward out of frame
      .to(openingTitle, { y: -96, autoAlpha: 0, duration: 0.65, ease: "power2.inOut" }, 0.0)
      // Weighted camera bank + macro zoom into Left Favorites Sidebar
      .to(rig, {
        rotationX: 5,
        rotationY: 22,
        rotationZ: 1.4,
        xPercent: 5.3,
        y: 0,
        scale: 0.87,
        duration: 1.05,
        ease: "power2.inOut"
      }, 0.25)
      // Level out micro-bank softly as camera settles
      .to(rig, { rotationZ: 0, duration: 0.45, ease: "power2.out" }, 1.1)
      // Specular glass sheen sweeps smoothly during bank
      .to(specular, { xPercent: 32, opacity: 0.85, duration: 1.15 }, 0.25)
      .to(voidGlow, { xPercent: -20, scale: 1.18, opacity: 1, duration: 1.1 }, 0.25)
      // Non-focused layers melt smoothly into studio shadow while Sidebar lifts & blooms
      .to([titlebar, statusbar, tabsLayer, centerLayer, inspectorLayer], { opacity: 0.15, duration: 0.8 }, 0.55)
      .to(sidebarLayer, { x: -27, z: 213, scale: 1.15, "--spot": 1, opacity: 1, duration: 0.95, ease: "power2.out" }, 0.55)
      .to(scrimRight, { opacity: 1, duration: 0.65 }, 0.75);

    cardEnter(card1, 0.92);

    // =========================================================================
    // ACT 1 -> 2 (2.45 -> 4.85): SIDEBAR TO PHYSICAL TABS & BREADCRUMBS (Copy LEFT)
    // =========================================================================
    cardExit(card1, 2.35);

    master
      // Scrim clears & Sidebar smoothly seats flush back into chassis
      .to(scrimRight, { opacity: 0, duration: 0.45 }, 2.45)
      .to(sidebarLayer, { x: 0, z: 0, scale: 1, "--spot": 0, duration: 0.65, ease: "power2.inOut" }, 2.55)
      // Mid-flight luminous hardware breath: chassis brightens briefly while banking right!
      .to([titlebar, statusbar, tabsLayer, centerLayer, inspectorLayer, sidebarLayer], { opacity: 0.68, duration: 0.45 }, 2.65)
      // Smooth sweeping arc from left to right with gentle aerodynamic bank
      .to(rig, {
        rotationX: 14,
        rotationY: -15,
        rotationZ: -1.6,
        xPercent: 28,
        y: 222,
        scale: 0.92,
        duration: 1.15,
        ease: "power2.inOut"
      }, 2.75)
      .to(rig, { rotationZ: 0, duration: 0.45, ease: "power2.out" }, 3.7)
      .to(specular, { xPercent: -28, opacity: 0.72, duration: 1.15 }, 2.75)
      .to(voidGlow, { xPercent: 20, yPercent: -12, duration: 1.1 }, 2.75)
      // Tabs detach forward & bloom while surroundings soften into dark studio void
      .to([titlebar, statusbar, sidebarLayer, centerLayer, inspectorLayer], { opacity: 0.15, duration: 0.7 }, 3.25)
      .to(tabsLayer, { y: -21, z: 192, scale: 1.08, "--spot": 1, opacity: 1, duration: 0.85, ease: "power2.out" }, 3.25)
      .to(scrimLeft, { opacity: 1, duration: 0.6 }, 3.35);

    cardEnter(card2, 3.52);

    // =========================================================================
    // ACT 2 -> 3 (4.65 -> 8.65): ADAPTIVE VIEWS (Zoom into Cols -> List -> Dual Pane, Copy LEFT)
    // =========================================================================
    cardExit(card2, 4.55);

    master
      // Tabs glide flush back home while camera glides down into Miller Columns
      .to(tabsLayer, { y: 0, z: 0, scale: 1, "--spot": 0, duration: 0.6, ease: "power2.inOut" }, 4.65)
      .to([titlebar, statusbar, tabsLayer], { opacity: 0.78, duration: 0.7 }, 4.8)
      .to([sidebarLayer, inspectorLayer], { opacity: 0.16, duration: 0.7 }, 4.8)
      .to(rig, {
        rotationX: 6,
        rotationY: -12,
        rotationZ: 0.8,
        xPercent: 12,
        y: 16,
        scale: 0.72,
        duration: 0.85,
        ease: "power2.inOut"
      }, 4.7)
      .to(rig, { rotationZ: 0, duration: 0.35, ease: "power2.out" }, 5.35)
      .to(centerLayer, { opacity: 1, "--spot": 1, duration: 0.7 }, 4.85)
      .to(voidGlow, { xPercent: 14, yPercent: 0, duration: 0.9 }, 4.8);

    cardEnter(card3, 5.15);

    master
      // PHASE 3A (5.2 -> 6.0): Slow, tactile macro zoom into Miller Columns before switching
      .to(rig, {
        rotationX: 3,
        rotationY: -8,
        xPercent: 12.7,
        y: 12,
        scale: 0.87,
        duration: 0.95,
        ease: "sine.inOut"
      }, 5.25)
      .to(centerLayer, { z: 120, duration: 0.9, ease: "sine.inOut" }, 5.25)

      // PHASE 3B (5.88 -> 7.25): LIQUID DEPTH CROSS-MORPH: Columns -> List View
      .to(viewCols, { autoAlpha: 0, scale: 0.95, y: -20, duration: 0.42, ease: "power2.inOut" }, 5.88)
      .fromTo(
        viewList,
        { autoAlpha: 0, scale: 1.05, y: 20 },
        { autoAlpha: 1, scale: 1, y: 0, duration: 0.46, ease: "power2.out" },
        5.96
      )
      // Gentle cinematic drift while holding Custom List View
      .to(rig, {
        rotationX: 2,
        rotationY: -4,
        scale: 0.90,
        duration: 1.15,
        ease: "sine.inOut"
      }, 6.1)
      .to(specular, { xPercent: 12, opacity: 0.65, duration: 1.1 }, 6.1)

      // PHASE 3C (7.25 -> 8.55): LIQUID DEPTH CROSS-MORPH: List View -> Dual Pane
      .to(viewList, { autoAlpha: 0, scale: 0.95, y: -20, duration: 0.42, ease: "power2.inOut" }, 7.25)
      .fromTo(
        viewDual,
        { autoAlpha: 0, scale: 1.05, y: 20 },
        { autoAlpha: 1, scale: 1, y: 0, duration: 0.46, ease: "power2.out" },
        7.33
      )
      // Smooth glide out slightly to frame both Dual Pane halves cleanly
      .to(rig, {
        rotationX: 4,
        rotationY: -9,
        xPercent: 12,
        scale: 0.83,
        duration: 0.95,
        ease: "sine.inOut"
      }, 7.3);

    // =========================================================================
    // ACT 3 -> 4 (8.45 -> 10.45): ADAPTIVE VIEWS TO TERMINAL & ⌘K (Copy RIGHT)
    // =========================================================================
    cardExit(card3, 8.35);

    master
      .to(scrimLeft, { opacity: 0, duration: 0.45 }, 8.45)
      .to(centerLayer, { z: 0, "--spot": 0, duration: 0.65, ease: "power2.inOut" }, 8.5)
      // Seamlessly reset Dual Pane back to Columns mid-flight during the sweep
      .to(viewDual, { autoAlpha: 0, scale: 0.96, duration: 0.35 }, 8.65)
      .to(viewCols, { autoAlpha: 1, scale: 1, y: 0, duration: 0.35 }, 8.75)
      // Sweep LEFT with soft bank & specular flash
      .to(rig, {
        rotationX: 9,
        rotationY: 13,
        rotationZ: 1.5,
        xPercent: -2.7,
        y: -18,
        scale: 0.71,
        duration: 1.1,
        ease: "power2.inOut"
      }, 8.6)
      .to(rig, { rotationZ: 0, duration: 0.45, ease: "power2.out" }, 9.45)
      .to(specular, { xPercent: 28, opacity: 0.8, duration: 1.05 }, 8.6)
      .to(voidGlow, { xPercent: -18, yPercent: 6, duration: 1.05 }, 8.6)
      .to([titlebar, tabsLayer, sidebarLayer, centerLayer, inspectorLayer], { opacity: 0.22, duration: 0.7 }, 8.85)
      // Terminal slides smoothly up from bottom deck, then ⌘K Palette descends smoothly in Z-space
      .to(terminalLayer, { x: 36, y: 0, z: 144, scale: 1.0, autoAlpha: 1, duration: 0.65, ease: "power2.out" }, 8.95)
      .to(paletteLayer, { z: 262, y: -15, scale: 1.10, autoAlpha: 1, duration: 0.6, ease: "power2.out" }, 9.15)
      .to(scrimRight, { opacity: 1, duration: 0.55 }, 9.15);

    cardEnter(card4, 9.32);

    // =========================================================================
    // ACT 4 -> 5 (10.35 -> 12.25): TERMINAL & ⌘K TO MEDIA INSPECTOR (Copy LEFT)
    // =========================================================================
    cardExit(card4, 10.25);

    master
      .to(scrimRight, { opacity: 0, duration: 0.45 }, 10.35)
      .to(paletteLayer, { z: 340, y: -42, scale: 0.94, autoAlpha: 0, duration: 0.5, ease: "power2.in" }, 10.35)
      .to(terminalLayer, { x: 0, y: 110, z: 0, scale: 0.96, autoAlpha: 0, duration: 0.5, ease: "power2.in" }, 10.4)
      // Mid-flight hardware breath during sweep back to Right
      .to([titlebar, statusbar, tabsLayer, sidebarLayer, centerLayer, inspectorLayer], { opacity: 0.65, duration: 0.45 }, 10.5)
      .to(rig, {
        rotationX: 5,
        rotationY: -21,
        rotationZ: -1.6,
        xPercent: -9.3,
        y: -26,
        scale: 0.83,
        duration: 1.15,
        ease: "power2.inOut"
      }, 10.55)
      .to(rig, { rotationZ: 0, duration: 0.45, ease: "power2.out" }, 11.45)
      .to(specular, { xPercent: -24, opacity: 0.72, duration: 1.1 }, 10.55)
      .to(voidGlow, { xPercent: 18, yPercent: 0, duration: 1.1 }, 10.55)
      // Media Inspector lifts forward & blooms while swatches cascade gently in 3D Z-space
      .to([titlebar, statusbar, tabsLayer, sidebarLayer, centerLayer], { opacity: 0.14, duration: 0.7 }, 10.95)
      .to(inspectorLayer, { x: 6, z: 198, scale: 1.13, "--spot": 1, opacity: 1, duration: 0.85, ease: "power2.out" }, 10.95)
      .to(swatches, { z: (i) => 68 + i * 24, y: (i) => -4.5 - i * 2.2, stagger: 0.055, duration: 0.7, ease: "power2.out" }, 11.15)
      .to(scrimLeft, { opacity: 1, duration: 0.55 }, 11.1);

    cardEnter(card5, 11.25);

    // =========================================================================
    // FINALE CURTAIN CLOSE (12.35 -> 13.4): Smooth tuck-in before unpinning into Built-In Tools
    // =========================================================================
    cardExit(card5, 12.35);

    master
      .to(scrimLeft, { opacity: 0, duration: 0.45 }, 12.4)
      .to(swatches, { z: 0, y: 0, stagger: 0.03, duration: 0.5, ease: "power2.inOut" }, 12.45)
      .to(inspectorLayer, { x: 0, z: 0, scale: 1, "--spot": 0, duration: 0.7, ease: "power2.inOut" }, 12.5)
      .to([titlebar, statusbar, tabsLayer, sidebarLayer, centerLayer, inspectorLayer], { opacity: 1, duration: 0.7 }, 12.55)
      .to(rig, {
        rotationX: 5,
        rotationY: 0,
        rotationZ: 0,
        xPercent: 0,
        y: 0,
        scale: 0.60,
        duration: 0.85,
        ease: "power2.inOut"
      }, 12.55)
      .to(voidGlow, { xPercent: 0, yPercent: 0, scale: 1, duration: 0.85 }, 12.55);

    // Smooth jump helper to any timeline unit (0..13.4)
    function scrollToTimelineUnit(unit) {
      const st = master.scrollTrigger;
      if (!st) return;
      const p = Math.max(0, Math.min(1, unit / 13.4));
      const scrollTarget = st.start + (st.end - st.start) * p;
      window.scrollTo({ top: scrollTarget, behavior: "smooth" });
    }

    // Clickable right-edge glowing icon rail nodes (land squarely at each settled sweet spot!)
    const actUnitTargets = [0.0, 1.7, 4.1, 5.7, 9.85, 11.9];
    railNodes.forEach((node) => {
      node.addEventListener("click", () => {
        const target = node.getAttribute("data-rail") || "";
        if (target.startsWith("act:")) {
          const idx = Number(target.split(":")[1]);
          if (!Number.isNaN(idx)) scrollToTimelineUnit(actUnitTargets[idx] ?? 0);
        } else if (target.startsWith("section:")) {
          const id = target.split(":")[1];
          const el = document.getElementById(id);
          if (el) el.scrollIntoView({ behavior: "smooth", block: "start" });
        }
      });
    });

    // Clickable Adaptive Views mode pills jump cleanly to Columns / List / Dual Pane sweet spots
    const modeUnitTargets = { columns: 5.7, list: 6.75, dual: 8.05 };
    liveModeBtns.forEach((btn) => {
      btn.addEventListener("click", () => {
        const mode = btn.dataset.mode;
        if (mode && modeUnitTargets[mode] !== undefined) {
          scrollToTimelineUnit(modeUnitTargets[mode]);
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
