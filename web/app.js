document.addEventListener("DOMContentLoaded", () => {
  if (typeof window.gsap === "undefined" || typeof window.ScrollTrigger === "undefined") return;

  const { gsap, ScrollTrigger } = window;
  gsap.registerPlugin(ScrollTrigger);

  const mm = gsap.matchMedia();

  mm.add("(min-width: 960px) and (prefers-reduced-motion: no-preference)", () => {
    const rig = document.getElementById("monolith-rig");
    const openingTitle = document.getElementById("opening-title");
    const backplate = document.getElementById("layer-backplate");
    const tabsLayer = document.getElementById("layer-tabs");
    const sidebarLayer = document.getElementById("layer-sidebar");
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

    const actCopies = Array.from(document.querySelectorAll(".act-copy"));
    const chapBtns = Array.from(document.querySelectorAll(".chap-btn"));

    let currentView = "columns";
    let currentChapter = 0;

    function setViewMode(mode) {
      if (mode === currentView) return;
      currentView = mode;
      viewCols?.classList.toggle("is-visible", mode === "columns");
      viewList?.classList.toggle("is-visible", mode === "list");
      viewDual?.classList.toggle("is-visible", mode === "dual");
      rockerBtns.forEach((b) => b.classList.toggle("is-on", b.dataset.mode === mode));
      if (tbViewLabel) {
        tbViewLabel.textContent = mode === "columns" ? "Columns" : mode === "list" ? "List" : "Dual Pane";
      }
    }

    function setChapter(index) {
      if (index === currentChapter) return;
      currentChapter = index;
      chapBtns.forEach((b, i) => b.classList.toggle("is-active", i === index));
      actCopies.forEach((el) => {
        const actNum = Number(el.getAttribute("data-act"));
        el.classList.toggle("is-active", actNum === index);
      });
    }

    // Initial dramatic Mac-Studio macro angle: tilted & zoomed in emerging from dark void
    gsap.set(rig, {
      rotationX: 38,
      rotationY: -18,
      rotationZ: -4,
      scale: 1.14,
      y: 135,
      transformPerspective: 2200
    });
    gsap.set(backplate, { z: -12, opacity: 0 });
    gsap.set(terminalLayer, { y: 80, z: 0, opacity: 0 });
    gsap.set(paletteLayer, { z: 240, y: -30, scale: 0.92, opacity: 0 });

    const master = gsap.timeline({
      defaults: { ease: "power1.inOut" },
      scrollTrigger: {
        trigger: "#stage-reveal",
        start: "top top",
        end: "+=5400",
        pin: ".reveal-viewport",
        scrub: 1.0,
        anticipatePin: 1,
        onUpdate: (self) => {
          const p = self.progress;

          // Chapter indicator & keynote copy sync
          if (p < 0.14) setChapter(0);
          else if (p < 0.34) setChapter(1);
          else if (p < 0.56) setChapter(2);
          else if (p < 0.74) setChapter(3);
          else if (p < 0.90) setChapter(4);
          else setChapter(5);

          // Live view switching during Act 2 (Views)
          if (p < 0.38) setViewMode("columns");
          else if (p < 0.47) setViewMode("list");
          else if (p < 0.57) setViewMode("dual");
          else setViewMode("columns");
        }
      }
    });

    // ========================================================
    // ACT 0 -> 1 (0.0 -> 1.0): Opening Title Lifts Away & Monolith Unfolds Flat
    // ========================================================
    master
      .to(openingTitle, { y: -90, autoAlpha: 0, duration: 0.65, ease: "power2.in" }, 0)
      .to(rig, { rotationX: 16, rotationY: -24, rotationZ: 0, scale: 0.82, y: -56, duration: 1.1 }, 0.25)
      .to(specular, { xPercent: 30, opacity: 0.85, duration: 1.0 }, 0.25)

      // ========================================================
      // ACT 1 (1.1 -> 2.1): TRUE 3D EXPLODED LAYER SEPARATION
      // ========================================================
      .to(backplate, { z: -120, y: 24, opacity: 1, duration: 0.9 }, 1.15)
      .to(sidebarLayer, { x: -46, z: 75, rotationY: 8, duration: 0.9 }, 1.15)
      .to(tabsLayer, { y: -38, z: 95, rotationX: -6, duration: 0.9 }, 1.15)
      .to(inspectorLayer, { x: 48, z: 115, rotationY: -8, duration: 0.9 }, 1.15)
      .to(voidGlow, { scale: 1.3, opacity: 1, duration: 0.9 }, 1.15)

      // ========================================================
      // ACT 2 (2.2 -> 3.4): MAGNETIC SNAP-BACK + LIVE VIEW MORPH (Columns -> List -> Dual)
      // ========================================================
      .to(backplate, { z: -12, y: 0, opacity: 0, duration: 0.65 }, 2.2)
      .to(sidebarLayer, { x: 0, z: 0, rotationY: 0, duration: 0.65 }, 2.2)
      .to(tabsLayer, { y: 0, z: 0, rotationX: 0, duration: 0.65 }, 2.2)
      .to(inspectorLayer, { x: 0, z: 0, rotationY: 0, duration: 0.65 }, 2.2)
      .to(rig, { rotationY: 14, rotationX: 6, scale: 0.90, y: -62, duration: 0.85 }, 2.25)
      // Subtle spin across List -> Dual transition
      .to(rig, { rotationY: -8, rotationX: 4, scale: 0.94, y: -64, duration: 0.9 }, 3.1)

      // ========================================================
      // ACT 3 (4.0 -> 5.2): TERMINAL SHELF DEPLOYS + ⌘K PALETTE FLOATS AT Z=+160px
      // ========================================================
      .to(rig, { rotationX: 14, rotationY: -10, scale: 0.86, y: -68, duration: 0.7 }, 4.0)
      .to(terminalLayer, { y: 0, z: 58, opacity: 1, duration: 0.65 }, 4.15)
      .to(paletteLayer, { z: 165, y: 0, scale: 1, opacity: 1, duration: 0.65 }, 4.55)

      // ========================================================
      // ACT 4 (5.3 -> 6.4): RETRACT OVERLAYS -> MACRO ZOOM INTO MEDIA INSPECTOR & 3D SWATCHES
      // ========================================================
      .to(paletteLayer, { z: 220, y: -24, opacity: 0, duration: 0.45 }, 5.3)
      .to(terminalLayer, { y: 60, z: 0, opacity: 0, duration: 0.45 }, 5.3)
      .to(rig, { rotationY: -22, rotationX: 5, xPercent: -20, y: -54, scale: 1.12, duration: 0.85 }, 5.45)
      .to(swatches, { z: (i) => 42 + i * 14, y: (i) => -4 - i * 2, stagger: 0.06, duration: 0.65 }, 5.7)

      // ========================================================
      // ACT 5 (6.5 -> 7.4): FINAL FULL MONOLITH LOCK-IN
      // ========================================================
      .to(swatches, { z: 0, y: 0, duration: 0.5 }, 6.55)
      .to(rig, { rotationX: 0, rotationY: 0, rotationZ: 0, xPercent: 0, y: -56, scale: 0.86, duration: 0.85 }, 6.6)
      .to(specular, { xPercent: -10, opacity: 0.4, duration: 0.85 }, 6.6);

    // Clickable chapter scrubber pill smoothly scrolls directly to each act!
    const chapterProgress = [0.0, 0.24, 0.44, 0.65, 0.82, 0.97];
    chapBtns.forEach((btn, idx) => {
      btn.addEventListener("click", () => {
        const st = master.scrollTrigger;
        if (!st) return;
        const targetScroll = st.start + (st.end - st.start) * chapterProgress[idx];
        window.scrollTo({ top: targetScroll, behavior: "smooth" });
      });
    });

    // Subtle stat-tile entrance
    ScrollTrigger.batch(".stat-tile", {
      start: "top 88%",
      once: true,
      onEnter: (batch) => {
        gsap.fromTo(
          batch,
          { y: 26, opacity: 0.2 },
          { y: 0, opacity: 1, duration: 0.6, stagger: 0.08, ease: "power3.out", clearProps: "transform" }
        );
      }
    });
  });
});
