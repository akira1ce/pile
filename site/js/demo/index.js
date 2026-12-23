import {
  INITIAL_SIZES,
  PRESETS,
  WINDOW_ORDER,
  WINDOW_TITLES,
  canvasFrames,
  stackedFrames,
} from "./layouts.js";
import {
  applyFrame,
  buildStage,
  fitStage,
  placeSwitcherHighlight,
  setFocus,
  setSwitcherOpen,
} from "./stage.js";

function renderKeys(keys) {
  return keys
    .map((key, index) => `${index > 0 ? '<span class="demo-key-plus">+</span>' : ""}<kbd class="demo-key">${key}</kbd>`)
    .join("");
}

export function initDemo({ reducedMotion }) {
  const stage = document.querySelector("[data-demo-stage]");
  if (!stage) return;

  const view = buildStage(stage);
  fitStage(stage);

  const sizes = Object.fromEntries(
    WINDOW_ORDER.map((id) => [id, { ...INITIAL_SIZES[id] }])
  );
  let expanded = true;
  let active = "notes";
  let switcherOpen = false;
  let switcherIndex = WINDOW_ORDER.indexOf(active);
  let demoHot = false;

  const toggleButton = document.querySelector('[data-demo-action="toggle"]');
  const toggleLabel = document.querySelector("[data-demo-toggle-label]");
  const switcherButton = document.querySelector('[data-demo-action="switcher"]');

  function setHud(keys, label) {
    view.hudKeys.innerHTML = renderKeys(keys);
    view.hudLabel.textContent = label;
    if (!reducedMotion) {
      view.hudInner.animate([
        { transform: "scale(0.985)", opacity: 0.7 },
        { transform: "scale(1)", opacity: 1 },
      ], { duration: 180, easing: "ease-out" });
    }
  }

  function render() {
    const frames = expanded
      ? canvasFrames(sizes, active)
      : stackedFrames(sizes, active);

    WINDOW_ORDER.forEach((id) => {
      applyFrame(view.windows[id].el, frames[id]);
    });
    setFocus(view, active);

    if (switcherOpen) {
      switcherIndex = WINDOW_ORDER.indexOf(active);
      placeSwitcherHighlight(view, switcherIndex);
    }

    if (toggleLabel) {
      toggleLabel.textContent = expanded ? "收起画布" : "展开画布";
    }
    toggleButton?.setAttribute("aria-pressed", String(expanded));
    switcherButton?.classList.toggle("is-active", switcherOpen);
    switcherButton?.setAttribute("aria-expanded", String(switcherOpen));
  }

  function announce(keys, label) {
    setHud(keys, label);
  }

  function activate(id, { keys = null, label = null } = {}) {
    active = id;
    render();
    if (keys) announce(keys, label || `聚焦 ${WINDOW_TITLES[id]}`);
  }

  function toggleCanvas() {
    expanded = !expanded;
    if (switcherOpen) closeSwitcher();
    render();
    announce(
      ["⌥", "·"],
      expanded ? "横向画布 · 当前窗口居中" : `收起画布 · 沿用 ${WINDOW_TITLES[active]} 的尺寸`
    );
  }

  function step(direction) {
    if (switcherOpen) closeSwitcher();
    if (!expanded) expandCanvas();
    const index = WINDOW_ORDER.indexOf(active);
    const next = (index + direction + WINDOW_ORDER.length) % WINDOW_ORDER.length;
    active = WINDOW_ORDER[next];
    render();
    announce(
      ["⌥", "⌘", direction < 0 ? "←" : "→"],
      `${WINDOW_TITLES[active]} 移到屏幕中央`
    );
  }

  function expandCanvas() {
    expanded = true;
    render();
  }

  function applyPreset(number) {
    const size = PRESETS[number];
    if (!size) return;
    sizes[active] = { ...size };
    if (switcherOpen) closeSwitcher();
    render();
    announce(["⌥", String(number)], `居中到预设 ${number} · ${size.w}×${size.h}`);
  }

  function openSwitcher() {
    switcherOpen = true;
    switcherIndex = WINDOW_ORDER.indexOf(active);
    setSwitcherOpen(view, true);
    placeSwitcherHighlight(view, switcherIndex);
    render();
    announce(["⌥", "Tab"], "选择窗口 · 画布中会自动居中");
  }

  function closeSwitcher() {
    switcherOpen = false;
    setSwitcherOpen(view, false);
    switcherButton?.classList.remove("is-active");
    switcherButton?.setAttribute("aria-expanded", "false");
  }

  function cycleSwitcher(direction = 1) {
    switcherIndex = (switcherIndex + direction + WINDOW_ORDER.length) % WINDOW_ORDER.length;
    placeSwitcherHighlight(view, switcherIndex);
    const id = WINDOW_ORDER[switcherIndex];
    announce(["⌥", "Tab"], WINDOW_TITLES[id]);
  }

  function commitSwitcher() {
    const id = WINDOW_ORDER[switcherIndex];
    closeSwitcher();
    active = id;
    expanded = true;
    render();
    announce(["⌥", "Tab"], `${WINDOW_TITLES[id]} · 已居中`);
  }

  WINDOW_ORDER.forEach((id) => {
    const { el } = view.windows[id];
    el.addEventListener("click", () => {
      if (switcherOpen) {
        closeSwitcher();
        return;
      }
      if (!expanded) {
        toggleCanvas();
        return;
      }
      activate(id, { label: `${WINDOW_TITLES[id]} · 当前窗口` });
    });
    el.addEventListener("keydown", (event) => {
      if (event.key === "Enter" || event.key === " ") {
        event.preventDefault();
        el.click();
      }
    });
  });

  view.switcherItems.forEach((item, index) => {
    item.addEventListener("mouseenter", () => {
      switcherIndex = index;
      placeSwitcherHighlight(view, switcherIndex);
    });
    item.addEventListener("click", () => {
      switcherIndex = index;
      commitSwitcher();
    });
  });

  document.querySelectorAll("[data-demo-action]").forEach((button) => {
    button.addEventListener("click", () => {
      const action = button.dataset.demoAction;
      if (action === "toggle") toggleCanvas();
      else if (action === "prev") step(-1);
      else if (action === "next") step(1);
      else if (action === "switcher") {
        if (switcherOpen) closeSwitcher();
        else openSwitcher();
      } else if (action === "preset") applyPreset(Number(button.dataset.preset));
    });
  });

  stage.addEventListener("pointerenter", () => { demoHot = true; });
  stage.addEventListener("pointerleave", () => { demoHot = false; });
  stage.addEventListener("focusin", () => { demoHot = true; });
  stage.addEventListener("focusout", () => { demoHot = false; });

  window.addEventListener("keydown", (event) => {
    const hot = demoHot || stage.contains(document.activeElement);
    if (!hot && !switcherOpen) return;

    if (switcherOpen) {
      if (event.key === "Tab" || event.key === "ArrowRight") {
        event.preventDefault();
        cycleSwitcher(event.shiftKey ? -1 : 1);
        return;
      }
      if (event.key === "ArrowLeft") {
        event.preventDefault();
        cycleSwitcher(-1);
        return;
      }
      if (event.key === "Enter") {
        event.preventDefault();
        commitSwitcher();
        return;
      }
      if (event.key === "Escape") {
        event.preventDefault();
        closeSwitcher();
        return;
      }
    }

    if (event.altKey && (event.code === "Backquote" || event.key === "`" || event.key === "·")) {
      event.preventDefault();
      toggleCanvas();
      return;
    }
    if (event.altKey && event.key === "ArrowLeft") {
      event.preventDefault();
      step(-1);
      return;
    }
    if (event.altKey && event.key === "ArrowRight") {
      event.preventDefault();
      step(1);
      return;
    }
    if (event.altKey && /^Digit[1-3]$/.test(event.code)) {
      event.preventDefault();
      applyPreset(Number(event.code.slice(-1)));
      return;
    }
    if (event.altKey && event.key === "Tab") {
      event.preventDefault();
      openSwitcher();
    }
  });

  render();
  placeSwitcherHighlight(view, switcherIndex);
  setHud(["⌥", "·"], "横向画布 · 当前窗口居中");
}
