/**
 * Timeline preview clock for QA framebuffer capture.
 * Reads window.TIMELINE_PREVIEW (injected by render_timeline.py).
 *
 * The clock keeps looping for the life of the page. ffmpeg -t on the host
 * decides how long to record — do not freeze here or the clip will be static.
 */
(function () {
  "use strict";

  const cfg = window.TIMELINE_PREVIEW || {};
  const loopSeconds = Math.max(1, Number(cfg.durationSeconds) || 90);
  const shouldLoop = cfg.loop !== false;
  const widgets = Array.from(document.querySelectorAll("[data-widget]"));
  const hud = document.getElementById("hud");
  const start = performance.now();

  function parseMs(el, attr, fallback) {
    const raw = el.getAttribute(attr);
    if (raw == null || raw === "") return fallback;
    const n = Number(raw);
    return Number.isFinite(n) ? n : fallback;
  }

  function setTransition(el, ms) {
    el.style.transitionDuration = `${Math.max(0, ms)}ms`;
  }

  function applyState(el, t) {
    const startS = parseMs(el, "data-start", 0);
    const durS = parseMs(el, "data-duration", 0);
    const endS = startS + durS;
    const tin = (el.getAttribute("data-transition-in") || "none").trim();
    const tout = (el.getAttribute("data-transition-out") || "none").trim();
    const tMs = parseMs(el, "data-transition-ms", 600);

    setTransition(el, tMs);

    const active = t >= startS && t < endS;
    const nearExit = active && tout === "fade" && t >= endS - tMs / 1000;

    el.classList.toggle("from-slideInLeft", tin === "slideInLeft");
    el.classList.toggle("from-slideInRight", tin === "slideInRight");
    el.classList.toggle("from-slideInUp", tin === "slideInUp");

    if (active && !nearExit) {
      el.classList.add("is-active");
      el.classList.remove("is-exit");
    } else if (nearExit) {
      el.classList.add("is-active", "is-exit");
    } else {
      el.classList.remove("is-active", "is-exit");
    }
  }

  function tick(now) {
    const elapsed = (now - start) / 1000;
    const t = shouldLoop ? elapsed % loopSeconds : Math.min(elapsed, loopSeconds);

    widgets.forEach((el) => applyState(el, t));
    if (hud) {
      hud.textContent = `t=${t.toFixed(1)}s / ${loopSeconds}s`;
    }
    requestAnimationFrame(tick);
  }

  requestAnimationFrame(tick);

  if (cfg.template === "reef-puzzle-interactive") {
    const placed = new Set();
    const habitatToLabel = {
      coral: "label-coral",
      seagrass: "label-seagrass",
      mangrove: "label-mangrove",
      "reef-life": "label-reef-life",
    };
    const pickToHabitat = {
      "pick-coral": "coral",
      "pick-seagrass": "seagrass",
      "pick-mangrove": "mangrove",
      "pick-reef-life": "reef-life",
    };

    function advanceRegion(regionName) {
      const layer = document.getElementById(`layer-${regionName}`);
      if (!layer) return;
      const items = Array.from(layer.querySelectorAll("[data-widget]"));
      const active = items.find((el) => el.classList.contains("is-active"));
      const idx = active ? items.indexOf(active) : -1;
      const next = items[idx + 1];
      if (next) {
        items.forEach((el) => {
          el.classList.remove("is-active", "is-exit");
        });
        next.classList.add("is-active");
      }
    }

    function showLabelOnPicture(picRegion, word) {
      const labelRegion = picRegion.replace(/^pic-/, "label-");
      advanceRegion(labelRegion);
      placed.add(labelRegion);
      const layer = document.getElementById(`layer-${labelRegion}`);
      if (layer) {
        const active = layer.querySelector("[data-widget].is-active");
        const band = active && active.querySelector(".band");
        if (band && word) band.textContent = word;
      }
      if (hud) hud.textContent = `placed: ${placed.size}/4`;
    }

    const picLayers = ["pic-coral", "pic-seagrass", "pic-mangrove", "pic-reef-life"];
    picLayers.forEach((pic) => {
      const layer = document.getElementById(`layer-${pic}`);
      if (!layer) return;
      layer.style.pointerEvents = "auto";
      layer.classList.add("puzzle-drop-target");
    });

    document.querySelectorAll(".interactive-button-widget").forEach((btn) => {
      const wid = btn.getAttribute("data-id") || "";
      const word = (btn.textContent || "").trim();
      let ghost = null;
      let overPic = null;

      function move(clientX, clientY) {
        if (!ghost) return;
        ghost.style.left = `${clientX}px`;
        ghost.style.top = `${clientY}px`;
        const el = document.elementFromPoint(clientX, clientY);
        const target = el && el.closest(".puzzle-drop-target");
        if (overPic && overPic !== target) overPic.classList.remove("drag-over");
        overPic = target || null;
        if (overPic) {
          overPic.classList.add("drag-over");
          const preview = overPic.querySelector(".drop-preview");
          if (preview) preview.textContent = word;
        }
      }

      let dragged = false;

      function end(clientX, clientY) {
        btn.classList.remove("dragging");
        if (ghost) {
          ghost.remove();
          ghost = null;
        }
        if (overPic) {
          dragged = true;
          overPic.classList.remove("drag-over");
          const preview = overPic.querySelector(".drop-preview");
          if (preview) preview.textContent = "";
          showLabelOnPicture(overPic.id.replace(/^layer-/, ""), word);
          btn.classList.add("placed");
          overPic = null;
        }
      }

      picLayers.forEach((pic) => {
        const layer = document.getElementById(`layer-${pic}`);
        if (!layer || layer.querySelector(".drop-preview")) return;
        const preview = document.createElement("div");
        preview.className = "drop-preview";
        layer.appendChild(preview);
      });

      btn.addEventListener("pointerdown", (e) => {
        if (btn.classList.contains("placed")) return;
        btn.setPointerCapture(e.pointerId);
        btn.classList.add("dragging");
        ghost = document.createElement("div");
        ghost.className = "drag-ghost";
        ghost.textContent = word;
        document.body.appendChild(ghost);
        move(e.clientX, e.clientY);
        e.preventDefault();
      });
      btn.addEventListener("pointermove", (e) => {
        if (!ghost) return;
        move(e.clientX, e.clientY);
      });
      btn.addEventListener("pointerup", (e) => {
        if (!ghost) return;
        end(e.clientX, e.clientY);
        btn.releasePointerCapture(e.pointerId);
        setTimeout(() => {
          dragged = false;
        }, 0);
      });
      btn.addEventListener("pointercancel", () => {
        btn.classList.remove("dragging");
        if (ghost) ghost.remove();
        ghost = null;
        if (overPic) overPic.classList.remove("drag-over");
      });

      btn.addEventListener("click", (e) => {
        if (ghost || dragged) return;
        const hid = pickToHabitat[wid];
        const label = hid && habitatToLabel[hid];
        if (label) {
          advanceRegion(label);
          placed.add(label);
          if (hud) hud.textContent = `matched: ${placed.size}/4`;
        }
        const targets = (btn.getAttribute("data-target-regions") || "")
          .split(",")
          .map((s) => s.trim())
          .filter(Boolean);
        targets.forEach((name) => {
          advanceRegion(name);
          placed.add(name);
        });
      });
    });
  }
})();
