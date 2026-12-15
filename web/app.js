document.addEventListener("DOMContentLoaded", () => {
  // 1. Physical Folder Tabs (keyboard + click)
  const tabs = Array.from(document.querySelectorAll('[role="tab"]'));
  const panels = Array.from(document.querySelectorAll('[role="tabpanel"]'));

  function activateTab(tab) {
    tabs.forEach((t) => t.setAttribute("aria-selected", t === tab ? "true" : "false"));
    const targetId = tab.getAttribute("aria-controls");
    panels.forEach((p) => {
      p.hidden = p.id !== targetId;
    });
  }

  tabs.forEach((tab, idx) => {
    tab.addEventListener("click", () => activateTab(tab));
    tab.addEventListener("keydown", (e) => {
      if (e.key === "ArrowRight") {
        e.preventDefault();
        const next = tabs[(idx + 1) % tabs.length];
        next.focus();
        activateTab(next);
      } else if (e.key === "ArrowLeft") {
        e.preventDefault();
        const prev = tabs[(idx - 1 + tabs.length) % tabs.length];
        prev.focus();
        activateTab(prev);
      }
    });
  });

  // 2. Click-to-copy Swatches
  const feedback = document.getElementById("swatch-feedback");
  document.querySelectorAll("[data-copy]").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const value = btn.getAttribute("data-copy");
      if (!value) return;
      try {
        await navigator.clipboard.writeText(value);
        if (feedback) feedback.textContent = "Copied " + value + " to clipboard";
      } catch {
        if (feedback) feedback.textContent = value;
      }
    });
  });

  // 3. Apple-Launch 3D Scroll Choreography (GSAP 3.13 + ScrollTrigger)
  if (typeof window.gsap === "undefined" || typeof window.ScrollTrigger === "undefined") return;

  const { gsap, ScrollTrigger } = window;
  gsap.registerPlugin(ScrollTrigger);

  const mm = gsap.matchMedia();

  mm.add("(min-width: 960px) and (prefers-reduced-motion: no-preference)", () => {
    const rig = document.getElementById("stage-rig");
    const sheen = document.getElementById("hardware-sheen");
    const beats = Array.from(document.querySelectorAll(".cinema-beat"));
    const dots = Array.from(document.querySelectorAll(".rail-dot"));
    let activeBeat = 0;

    function setBeat(index) {
      if (index === activeBeat) return;
      activeBeat = index;
      beats.forEach((el, i) => el.classList.toggle("is-active", i === index));
      dots.forEach((el, i) => el.classList.toggle("is-active", i === index));
    }

    if (rig) {
      // Starting sculpted 3D tilt before pin engages
      gsap.set(rig, {
        rotationX: 20,
        rotationY: -5,
        scale: 0.92,
        y: 12,
        transformPerspective: 1800
      });

      const cinemaTL = gsap.timeline({
        defaults: { ease: "none" },
        scrollTrigger: {
          trigger: "#cinema",
          start: "top 60px",
          end: "+=3000",
          pin: ".cinema-stage",
          scrub: 1.05,
          anticipatePin: 1,
          onUpdate: (self) => {
            const p = self.progress;
            if (p < 0.25) setBeat(0);
            else if (p < 0.52) setBeat(1);
            else if (p < 0.78) setBeat(2);
            else setBeat(3);
          }
        }
      });

      // Beat 0 -> 1: Pitch upright into crisp flat hero lock + diagonal sheen sweep
      cinemaTL
        .to(rig, { rotationX: 0, rotationY: 0, scale: 1.0, y: 0, duration: 1 }, 0)
        .to(sheen, { xPercent: 55, opacity: 0.9, duration: 1 }, 0)

        // Beat 1 -> 2: Yaw right & push in toward the Favorites Sidebar
        .to(rig, { rotationY: 16, rotationX: 4, xPercent: 8, scale: 1.07, duration: 1 }, 1)
        .to(sheen, { xPercent: 110, opacity: 0.45, duration: 1 }, 1)

        // Beat 2 -> 3: Sweep smoothly across Miller Columns & Terminal
        .to(rig, { rotationY: -3, rotationX: 6, xPercent: -2, scale: 1.05, duration: 1 }, 2)
        .to(sheen, { xPercent: 15, opacity: 0.75, duration: 1 }, 2)

        // Beat 3 -> 4: Yaw left & push in toward the Media Inspector & Swatches
        .to(rig, { rotationY: -16, rotationX: 4, xPercent: -9, scale: 1.08, duration: 1 }, 3)
        .to(sheen, { xPercent: 95, opacity: 0.55, duration: 1 }, 3);

      // Subtle living pointer weight on fine-pointer desktops
      if (window.matchMedia("(hover: hover) and (pointer: fine)").matches) {
        const slab = rig.querySelector(".hardware-slab");
        if (slab) {
          const quickRX = gsap.quickTo(slab, "rotationX", { duration: 0.45, ease: "power3.out" });
          const quickRY = gsap.quickTo(slab, "rotationY", { duration: 0.45, ease: "power3.out" });
          const stageEl = document.querySelector(".cinema-stage");
          stageEl?.addEventListener("pointermove", (e) => {
            const rect = stageEl.getBoundingClientRect();
            const nx = (e.clientX - rect.left) / rect.width - 0.5;
            const ny = (e.clientY - rect.top) / rect.height - 0.5;
            quickRY(nx * 5);
            quickRX(-ny * 3.5);
          });
          stageEl?.addEventListener("pointerleave", () => {
            quickRY(0);
            quickRX(0);
          });
        }
      }
    }

    // ACT 2: 3D Depth Separation on Architecture Plates (scrubbed entrance)
    const plates = gsap.utils.toArray(".arch-plate");
    if (plates.length) {
      plates.forEach((plate, i) => {
        gsap.fromTo(
          plate,
          {
            rotationX: 16,
            y: 44 + i * 18,
            scale: 0.96,
            transformPerspective: 1400
          },
          {
            rotationX: 0,
            y: 0,
            scale: 1,
            ease: "none",
            scrollTrigger: {
              trigger: "#arch-stack",
              start: "top 88%",
              end: "top 34%",
              scrub: 0.9
            }
          }
        );
      });
    }
  });
});
