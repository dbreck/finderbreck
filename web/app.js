// Interactive physical folder tabs and click-to-copy color swatches
document.addEventListener("DOMContentLoaded", () => {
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
});
