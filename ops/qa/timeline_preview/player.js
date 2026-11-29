/**
 * Timeline preview clock for QA framebuffer capture.
 * Reads window.TIMELINE_PREVIEW (injected by render_timeline.py).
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

    function habitatForLayer(layer) {
      if (!layer) return "";
      const h = layer.getAttribute("data-habitat");
      if (h) return h;
      const id = layer.id || "";
      const m = id.match(/^layer-(?:pic-|drop-)(.+)$/);
      return m ? m[1] : "";
    }

    function dropTargetAt(clientX, clientY) {
      const el = document.elementFromPoint(clientX, clientY);
      if (!el) return null;
      const layer = el.closest(".layer[data-habitat], .layer[data-drop-target]");
      return layer || null;
    }

    function showLabelOnPicture(picLayer, word, pickId) {
      const habitat = habitatForLayer(picLayer);
      const expected = pickId ? pickToHabitat[pickId] : "";
      if (expected && habitat && expected !== habitat) {
        advanceRegion("puzzle-progress");
        return false;
      }
      const labelRegion = habitat ? `label-${habitat}` : "";
      if (!labelRegion) return false;
      advanceRegion(labelRegion);
      placed.add(labelRegion);
      const labelLayer = document.getElementById(`layer-${labelRegion}`);
      if (labelLayer) {
        const active = labelLayer.querySelector("[data-widget].is-active");
        const band = active && active.querySelector(".band");
        if (band && word) band.textContent = word;
      }
      if (pickId) {
        const btn = document.querySelector(
          `.interactive-button-widget[data-id="${pickId}"]`
        );
        if (btn) btn.classList.add("placed");
      }
      if (hud) hud.textContent = `placed: ${placed.size}/4`;
      return true;
    }

    const picLayers = ["pic-coral", "pic-seagrass", "pic-mangrove", "pic-reef-life"];
    const dropLayers = [
      "drop-coral",
      "drop-seagrass",
      "drop-mangrove",
      "drop-reef-life",
    ];
    const touchLayers = [...new Set([...picLayers, ...dropLayers])];

    touchLayers.forEach((pic) => {
      const layer = document.getElementById(`layer-${pic}`);
      if (!layer) return;
      layer.style.pointerEvents = "auto";
      layer.classList.add("puzzle-drop-target");
    });

    let selectedPick = null;
    let selectedWord = "";

    touchLayers.forEach((pic) => {
      const layer = document.getElementById(`layer-${pic}`);
      if (!layer || layer.querySelector(".drop-preview")) return;
      const preview = document.createElement("div");
      preview.className = "drop-preview";
      layer.appendChild(preview);
    });

    document.querySelectorAll(".interactive-button-widget").forEach((btn) => {
      const wid = btn.getAttribute("data-id") || "";
      if (!wid.startsWith("pick-")) return;
      const word = (btn.textContent || "").trim();
      let ghost = null;
      let overPic = null;
      let dragActive = false;
      let startX = 0;
      let startY = 0;
      const DRAG_PX = 12;

      function clearOver() {
        if (overPic) overPic.classList.remove("drag-over");
        const preview = overPic && overPic.querySelector(".drop-preview");
        if (preview) preview.textContent = "";
        overPic = null;
      }

      function move(clientX, clientY) {
        if (!ghost) return;
        ghost.style.left = `${clientX}px`;
        ghost.style.top = `${clientY}px`;
        const target = dropTargetAt(clientX, clientY);
        if (overPic && overPic !== target) clearOver();
        overPic = target;
        if (overPic) {
          overPic.classList.add("drag-over");
          const preview = overPic.querySelector(".drop-preview");
          if (preview) preview.textContent = word;
        }
      }

      let dragged = false;

      function finishDrop(clientX, clientY) {
        btn.classList.remove("dragging");
        selectedPick = wid;
        selectedWord = word;
        document.querySelectorAll(".interactive-button-widget.pick-selected").forEach((el) => {
          el.classList.remove("pick-selected");
        });
        btn.classList.add("pick-selected");
        advanceRegion("puzzle-hint");
        const target = dropTargetAt(clientX, clientY);
        if (ghost) {
          ghost.remove();
          ghost = null;
        }
        if (target) {
          dragged = true;
          clearOver();
          const picName = habitatForLayer(target);
          const picLayer =
            document.getElementById(`layer-pic-${picName}`) || target;
          if (showLabelOnPicture(picLayer, word, wid)) {
            btn.classList.add("placed");
            selectedPick = null;
            selectedWord = "";
            btn.classList.remove("pick-selected");
          }
        }
      }

      btn.addEventListener("pointerdown", (e) => {
        if (btn.classList.contains("placed")) return;
        btn.setPointerCapture(e.pointerId);
        startX = e.clientX;
        startY = e.clientY;
        dragActive = false;
        e.preventDefault();
      });

      btn.addEventListener("pointermove", (e) => {
        if (btn.classList.contains("placed")) return;
        if (!dragActive) {
          const dx = e.clientX - startX;
          const dy = e.clientY - startY;
          if (dx * dx + dy * dy < DRAG_PX * DRAG_PX) return;
          dragActive = true;
          btn.classList.add("dragging");
          ghost = document.createElement("div");
          ghost.className = "drag-ghost";
          ghost.textContent = word;
          document.body.appendChild(ghost);
        }
        move(e.clientX, e.clientY);
      });

      btn.addEventListener("pointerup", (e) => {
        btn.releasePointerCapture(e.pointerId);
        if (dragActive) {
          finishDrop(e.clientX, e.clientY);
          setTimeout(() => {
            dragged = false;
          }, 0);
          return;
        }
        selectedPick = wid;
        selectedWord = word;
        document.querySelectorAll(".interactive-button-widget.pick-selected").forEach((el) => {
          el.classList.remove("pick-selected");
        });
        btn.classList.add("pick-selected");
        advanceRegion("puzzle-hint");
      });

      btn.addEventListener("pointercancel", () => {
        btn.classList.remove("dragging");
        if (ghost) ghost.remove();
        ghost = null;
        clearOver();
        dragActive = false;
      });
    });

    touchLayers.forEach((pic) => {
      const layer = document.getElementById(`layer-${pic}`);
      if (!layer) return;
      layer.addEventListener("pointerup", (e) => {
        if (!selectedPick || !selectedWord) return;
        if (showLabelOnPicture(layer, selectedWord, selectedPick)) {
          const btn = document.querySelector(
            `.interactive-button-widget[data-id="${selectedPick}"]`
          );
          if (btn) {
            btn.classList.add("placed");
            btn.classList.remove("pick-selected");
          }
          selectedPick = null;
          selectedWord = "";
        }
        e.preventDefault();
      });
    });
  }
})();