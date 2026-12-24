document.addEventListener("DOMContentLoaded", () => {
  // 1. Vertical-Rail Interactive App Tour
  const tourTabs = Array.from(document.querySelectorAll('#tour-rail .tour-step[role="tab"]'));
  const tourShots = Array.from(document.querySelectorAll(".tour-shot[data-shot]"));

  function activateTour(key, focusTab = false) {
    tourTabs.forEach((btn) => {
      const selected = btn.dataset.shot === key;
      btn.setAttribute("aria-selected", String(selected));
      btn.tabIndex = selected ? 0 : -1;
      if (selected && focusTab) btn.focus();
    });

    tourShots.forEach((shot) => {
      const isTarget = shot.dataset.shot === key;
      if (isTarget) {
        shot.hidden = false;
        window.requestAnimationFrame(() => shot.classList.add("is-active"));
      } else {
        shot.classList.remove("is-active");
        shot.hidden = true;
      }
    });
  }

  tourTabs.forEach((btn, idx) => {
    btn.addEventListener("click", () => activateTour(btn.dataset.shot || "columns"));
    btn.addEventListener("keydown", (e) => {
      let next = null;
      if (e.key === "ArrowDown" || e.key === "ArrowRight") next = tourTabs[(idx + 1) % tourTabs.length];
      else if (e.key === "ArrowUp" || e.key === "ArrowLeft") next = tourTabs[(idx - 1 + tourTabs.length) % tourTabs.length];
      else if (e.key === "Home") next = tourTabs[0];
      else if (e.key === "End") next = tourTabs[tourTabs.length - 1];
      if (next) {
        e.preventDefault();
        activateTour(next.dataset.shot || "columns", true);
      }
    });
  });

  // 2. Mini Quick Look Formatted / Raw & Edit / Save Demo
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
        qlMeta.textContent = qlEditing ? "Editing · Markdown · 92 bytes" : "Markdown · 92 bytes";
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
        qlMeta.textContent = "Saved · Markdown · 92 bytes";
        window.setTimeout(() => {
          if (!qlEditing && qlMeta) qlMeta.textContent = "Markdown · 92 bytes";
        }, 1400);
      }
    });

    qlCopy?.addEventListener("click", async () => {
      const text = qlRaw?.textContent || "";
      try { await navigator.clipboard.writeText(text); } catch { /* ignore */ }
      qlCopy.textContent = "Copied";
      window.setTimeout(() => { qlCopy.textContent = "Copy"; }, 1200);
    });
  }

  // 3. Interactive 11 Copy Path Formats Workbench
  const pathPills = Array.from(document.querySelectorAll("#path-pills button[data-path]"));
  const pathCode = document.getElementById("path-output-code");
  const pathCopyBtn = document.getElementById("path-copy-btn");
  const pathStatus = document.getElementById("path-copy-status");

  pathPills.forEach((pill) => {
    pill.addEventListener("click", () => {
      pathPills.forEach((p) => p.classList.toggle("is-on", p === pill));
      if (pathCode) pathCode.textContent = pill.dataset.path || "";
      if (pathStatus) pathStatus.textContent = `${pill.textContent} format ready`;
    });
  });

  pathCopyBtn?.addEventListener("click", async () => {
    const val = pathCode?.textContent || "";
    try { await navigator.clipboard.writeText(val); } catch { /* ignore */ }
    pathCopyBtn.textContent = "Copied";
    if (pathStatus) pathStatus.textContent = "Copied to clipboard";
    window.setTimeout(() => { pathCopyBtn.textContent = "Copy"; }, 1200);
  });

  // 4. Interactive #HEX Swatches
  const swatchChips = Array.from(document.querySelectorAll(".swatch-chip[data-copy]"));
  const swatchFeedback = document.getElementById("swatch-feedback");
  swatchChips.forEach((chip) => {
    chip.addEventListener("click", async () => {
      const hex = chip.getAttribute("data-copy") || "";
      try {
        await navigator.clipboard.writeText(hex);
        if (swatchFeedback) swatchFeedback.textContent = `Copied ${hex}`;
      } catch {
        if (swatchFeedback) swatchFeedback.textContent = `Selected ${hex}`;
      }
    });
  });
});
