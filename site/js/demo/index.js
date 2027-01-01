import {
  ALL_WINDOWS,
  DEFAULT_WIDTH_RATIO,
  FULL_WIDTH_RATIO,
  INITIAL_SIZES,
  PRESETS,
  STAGE,
  WIDTH_PRESETS,
  WINDOW_ORDER,
  WINDOW_TITLES,
  centeredFrame,
  columnLayout,
  stackedFrames,
} from "./layouts.js";
import {
  applyFrame,
  buildStage,
  fitStage,
  setFocus,
  setSwitcherOpen,
  setSwitcherSelection,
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
    ALL_WINDOWS.map((id) => [id, { ...INITIAL_SIZES[id] }])
  );
  let nextColumnId = 1;
  const makeColumn = (windowIds, widthRatio = DEFAULT_WIDTH_RATIO) => ({
    id: `col-${nextColumnId++}`,
    windowIds: [...windowIds],
    activeWindowId: windowIds[0],
    widthRatio,
    previousWidthRatio: null,
  });

  const columns = WINDOW_ORDER.map((id) => makeColumn([id]));
  let activeWindowId = "notes";
  let canvasActiveId = activeWindowId;
  const detached = [];
  columns.find((column) => column.windowIds.includes(canvasActiveId)).activeWindowId = canvasActiveId;
  let expanded = true;
  let switcherOpen = false;
  let switcherIndex = 0;
  let demoHot = false;
  const tabBars = new Map();

  const toggleButton = document.querySelector('[data-demo-action="toggle"]');
  const toggleLabel = document.querySelector("[data-demo-toggle-label]");
  const switcherButton = document.querySelector('[data-demo-action="switcher"]');
  const memberOrder = () => [...columns.flatMap((column) => column.windowIds), ...detached];
  const activeColumnIndex = () => {
    const index = columns.findIndex((column) => column.windowIds.includes(canvasActiveId));
    return index >= 0 ? index : 0;
  };
  const rejoinDetached = () => {
    detached.splice(0).forEach((id) => columns.push(makeColumn([id])));
    if (columns.some((column) => column.windowIds.includes(activeWindowId))) {
      canvasActiveId = activeWindowId;
    }
  };
  const arrow = (direction) => (direction < 0 ? "←" : "→");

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

  function announce(keys, label) {
    setHud(keys, label);
  }

  function setActiveWindow(id) {
    const column = columns.find((item) => item.windowIds.includes(id));
    if (column) {
      column.activeWindowId = id;
      canvasActiveId = id;
    } else if (!detached.includes(id)) {
      return;
    }
    activeWindowId = id;
  }

  function renderTabBars(layout) {
    const live = new Set();
    columns.forEach((column, index) => {
      if (!expanded || column.windowIds.length <= 1) return;
      const frame = layout[index]?.tabBarFrame;
      if (!frame) return;
      live.add(column.id);
      let bar = tabBars.get(column.id);
      if (!bar) {
        bar = document.createElement("div");
        bar.className = "demo-tabbar";
        view.canvas.append(bar);
        tabBars.set(column.id, bar);
      }
      const sig = `${column.windowIds.join(",")}|${column.activeWindowId}`;
      if (bar.dataset.sig !== sig) {
        bar.dataset.sig = sig;
        bar.replaceChildren(...column.windowIds.map((id) => {
          const button = document.createElement("button");
          button.type = "button";
          button.className = `demo-tabbar-item${id === column.activeWindowId ? " is-active" : ""}`;
          button.textContent = WINDOW_TITLES[id];
          button.setAttribute("aria-label", `切换到标签 ${WINDOW_TITLES[id]}`);
          button.addEventListener("click", (event) => {
            event.stopPropagation();
            selectWindow(id);
          });
          return button;
        }));
      }
      bar.style.left = `${frame.x}px`;
      bar.style.top = `${frame.y}px`;
      bar.style.width = `${frame.w}px`;
      bar.style.height = `${frame.h}px`;
    });
    for (const [id, bar] of tabBars) {
      if (!live.has(id)) {
        bar.remove();
        tabBars.delete(id);
      }
    }
  }

  function render() {
    const members = memberOrder();
    const memberSet = new Set(members);
    ALL_WINDOWS.forEach((id) => {
      view.windows[id].el.style.display = memberSet.has(id) ? "" : "none";
    });

    if (expanded) {
      const layout = columnLayout(columns, canvasActiveId);
      columns.forEach((column, index) => {
        const frame = layout[index].windowFrame;
        column.windowIds.forEach((id) => {
          const el = view.windows[id].el;
          applyFrame(el, frame);
          let z;
          if (id === activeWindowId) z = 40;
          else if (id === column.activeWindowId) z = 12 + index * 4 + 2;
          else z = 10 + index * 4;
          el.style.zIndex = String(z);
        });
      });
      detached.forEach((id, index) => {
        const el = view.windows[id].el;
        applyFrame(el, centeredFrame(sizes[id]));
        el.style.zIndex = String(id === activeWindowId ? 40 : 30 + index);
      });
      renderTabBars(layout);
    } else {
      const frames = members.length ? stackedFrames(sizes, activeWindowId) : {};
      members.forEach((id, index) => {
        const el = view.windows[id].el;
        applyFrame(el, frames[id]);
        el.style.zIndex = String(id === activeWindowId ? 40 : 10 + index);
      });
      renderTabBars([]);
    }
    setFocus(view, activeWindowId);

    ALL_WINDOWS.forEach((id) => {
      const item = view.switcher.querySelector(`[data-switcher-id="${id}"]`);
      if (item) item.style.display = "none";
    });
    members.forEach((id) => {
      const item = view.switcher.querySelector(`[data-switcher-id="${id}"]`);
      if (!item) return;
      item.style.display = "";
      view.switcher.append(item);
    });
    if (switcherOpen) {
      view.switcher.style.left = `${(STAGE.width - view.switcher.offsetWidth) / 2}px`;
      view.switcher.style.top = `${(STAGE.height - view.switcher.offsetHeight) / 2}px`;
      setSwitcherSelection(view, members[switcherIndex] || activeWindowId);
    }

    if (toggleLabel) {
      toggleLabel.textContent = expanded ? "收起画布" : "展开画布";
    }
    toggleButton?.setAttribute("aria-pressed", String(expanded));
    switcherButton?.classList.toggle("is-active", switcherOpen);
    switcherButton?.setAttribute("aria-expanded", String(switcherOpen));
    document.querySelectorAll([
      '[data-demo-action="movePrev"]',
      '[data-demo-action="moveNext"]',
      '[data-demo-action="width"]',
      '[data-demo-action="fullWidth"]',
      '[data-demo-action="tabs"]',
      '[data-demo-action="tabPrev"]',
      '[data-demo-action="tabNext"]',
      '[data-demo-action="newWindow"]',
    ].join(",")).forEach((button) => {
      button.disabled = !expanded;
    });
  }

  function selectWindow(id, { keys = null, label = null } = {}) {
    if (switcherOpen) closeSwitcher();
    if (!expanded) {
      toggleCanvas();
      return;
    }
    if (!columns.some((column) => column.windowIds.includes(id)) && !detached.includes(id)) return;
    setActiveWindow(id);
    render();
    if (keys) announce(keys, label || `聚焦 ${WINDOW_TITLES[id]}`);
  }

  function toggleCanvas() {
    if (!columns.length && !detached.length) return;
    expanded = !expanded;
    if (switcherOpen) closeSwitcher();
    rejoinDetached();
    render();
    announce(
      ["⌥", "·"],
      expanded ? "滚动列画布 · 当前列居中" : `收起画布 · 沿用 ${WINDOW_TITLES[activeWindowId]} 的尺寸`
    );
  }

  function focusStep(direction) {
    if (switcherOpen) closeSwitcher();
    if (!expanded) {
      expanded = true;
      rejoinDetached();
    }
    const current = activeColumnIndex();
    const next = Math.min(Math.max(current + direction, 0), columns.length - 1);
    if (next === current) {
      render();
      announce(["⌥⌘", arrow(direction)], direction < 0 ? "已在最左列" : "已在最右列");
      return;
    }
    activeWindowId = columns[next].activeWindowId;
    canvasActiveId = activeWindowId;
    render();
    announce(["⌥⌘", arrow(direction)], `聚焦 ${WINDOW_TITLES[activeWindowId]}`);
  }

  function moveActive(offset) {
    if (!expanded) {
      announce(["⌥⇧", arrow(offset)], "先展开画布");
      return;
    }
    const index = activeColumnIndex();
    const column = columns[index];
    const tabIndex = column.windowIds.indexOf(activeWindowId);
    if (column.windowIds.length > 1) {
      column.windowIds.splice(tabIndex, 1);
      if (column.activeWindowId === activeWindowId) {
        column.activeWindowId = column.windowIds[Math.min(tabIndex, column.windowIds.length - 1)];
      }
      columns.splice(offset > 0 ? index + 1 : index, 0, makeColumn([activeWindowId]));
      render();
      announce(["⌥⇧", arrow(offset)], `移出标签组 · ${WINDOW_TITLES[activeWindowId]}`);
      return;
    }
    const neighborIndex = index + offset;
    if (neighborIndex < 0 || neighborIndex >= columns.length) {
      announce(["⌥⇧", arrow(offset)], offset < 0 ? "已在最左列" : "已在最右列");
      return;
    }
    const neighbor = columns[neighborIndex];
    if (neighbor.windowIds.length > 1) {
      neighbor.windowIds.push(activeWindowId);
      neighbor.activeWindowId = activeWindowId;
      columns.splice(index, 1);
      render();
      announce(["⌥⇧", arrow(offset)], `并入标签组 · ${WINDOW_TITLES[activeWindowId]}`);
      return;
    }
    [columns[index], columns[neighborIndex]] = [columns[neighborIndex], columns[index]];
    render();
    announce(["⌥⇧", arrow(offset)], `交换位置 · ${WINDOW_TITLES[activeWindowId]}`);
  }

  function toggleTabs() {
    if (!expanded) {
      announce(["⌥", "T"], "先展开画布");
      return;
    }
    const index = activeColumnIndex();
    const column = columns[index];
    const tabIndex = column.windowIds.indexOf(activeWindowId);
    if (column.windowIds.length > 1) {
      column.windowIds.splice(tabIndex, 1);
      if (column.activeWindowId === activeWindowId) {
        column.activeWindowId = column.windowIds[Math.min(tabIndex, column.windowIds.length - 1)];
      }
      columns.splice(index + 1, 0, makeColumn([activeWindowId]));
      render();
      announce(["⌥", "T"], "已拆出标签");
      return;
    }
    if (index + 1 >= columns.length) {
      announce(["⌥", "T"], "右侧没有可合并的窗口");
      return;
    }
    const neighbor = columns[index + 1];
    if (neighbor.windowIds.length > 1) {
      neighbor.windowIds.push(activeWindowId);
      neighbor.activeWindowId = activeWindowId;
      columns.splice(index, 1);
    } else {
      column.windowIds.push(neighbor.windowIds[0]);
      column.activeWindowId = activeWindowId;
      columns.splice(index + 1, 1);
    }
    render();
    announce(["⌥", "T"], "已合并为标签组");
  }

  function stepTab(direction) {
    if (!expanded) {
      announce(["⌥", direction < 0 ? "↑" : "↓"], "先展开画布");
      return;
    }
    const column = columns[activeColumnIndex()];
    if (column.windowIds.length <= 1) {
      announce(["⌥", direction < 0 ? "↑" : "↓"], "当前列只有一个窗口");
      return;
    }
    const current = column.windowIds.indexOf(activeWindowId);
    const count = column.windowIds.length;
    const next = ((current + direction) % count + count) % count;
    column.activeWindowId = column.windowIds[next];
    activeWindowId = column.windowIds[next];
    canvasActiveId = activeWindowId;
    render();
    announce(["⌥", direction < 0 ? "↑" : "↓"], `标签 ${next + 1}/${count} · ${WINDOW_TITLES[activeWindowId]}`);
  }

  function cycleWidth() {
    if (!expanded) {
      announce(["⌥", "."], "先展开画布");
      return;
    }
    const column = columns[activeColumnIndex()];
    const next = WIDTH_PRESETS.find((ratio) => ratio > column.widthRatio + 0.001) ?? WIDTH_PRESETS[0];
    column.widthRatio = next;
    column.previousWidthRatio = null;
    render();
    announce(["⌥", "."], `列宽 ${Math.round(next * 100)}%`);
  }

  function toggleFullWidth() {
    if (!expanded) {
      announce(["⌥⇧", "F"], "先展开画布");
      return;
    }
    const column = columns[activeColumnIndex()];
    if (column.widthRatio >= FULL_WIDTH_RATIO - 0.001) {
      column.widthRatio = column.previousWidthRatio ?? DEFAULT_WIDTH_RATIO;
      column.previousWidthRatio = null;
      render();
      announce(["⌥⇧", "F"], "已恢复列宽");
    } else {
      column.previousWidthRatio = column.widthRatio;
      column.widthRatio = FULL_WIDTH_RATIO;
      render();
      announce(["⌥⇧", "F"], "整屏宽 95%");
    }
  }

  function addNewWindow() {
    if (!expanded) {
      announce([], "先展开画布");
      return;
    }
    if (columns.some((column) => column.windowIds.includes("new"))) {
      announce([], "新窗口已在画布中");
      return;
    }
    const index = activeColumnIndex();
    columns.splice(index + 1, 0, makeColumn(["new"]));
    activeWindowId = "new";
    canvasActiveId = "new";
    render();
    announce([], "新窗口已入列");
  }

  function applyPreset(number) {
    const size = PRESETS[number];
    if (!size) return;
    if (switcherOpen) closeSwitcher();
    let detachedFromCanvas = false;
    if (expanded) {
      const index = columns.findIndex((column) => column.windowIds.includes(activeWindowId));
      if (index >= 0) {
        detachedFromCanvas = true;
        const column = columns[index];
        const tabIndex = column.windowIds.indexOf(activeWindowId);
        column.windowIds.splice(tabIndex, 1);
        if (!column.windowIds.length) {
          columns.splice(index, 1);
        } else if (column.activeWindowId === activeWindowId) {
          column.activeWindowId = column.windowIds[Math.min(tabIndex, column.windowIds.length - 1)];
        }
        if (!columns.length) {
          expanded = false;
        } else {
          canvasActiveId = columns[Math.min(index, columns.length - 1)].activeWindowId;
        }
        detached.push(activeWindowId);
      }
    }
    sizes[activeWindowId] = { ...size };
    render();
    announce(
      ["⌥", String(number)],
      detachedFromCanvas ? `居中到预设 ${number} · 移出画布` : `居中到预设 ${number} · ${size.w}×${size.h}`
    );
  }

  function openSwitcher(step = 1) {
    const members = memberOrder();
    if (!members.length) return;
    switcherOpen = true;
    const anchor = members.indexOf(activeWindowId);
    switcherIndex = anchor < 0 ? 0 : (anchor + step + members.length) % members.length;
    setSwitcherOpen(view, true);
    render();
    announce(["⌥", "Tab"], WINDOW_TITLES[members[switcherIndex]]);
  }

  function closeSwitcher() {
    switcherOpen = false;
    setSwitcherOpen(view, false);
    switcherButton?.classList.remove("is-active");
    switcherButton?.setAttribute("aria-expanded", "false");
  }

  function cycleSwitcher(direction = 1) {
    const members = memberOrder();
    if (!members.length) return;
    switcherIndex = (switcherIndex + direction + members.length) % members.length;
    setSwitcherSelection(view, members[switcherIndex]);
    announce(["⌥", "Tab"], WINDOW_TITLES[members[switcherIndex]]);
  }

  function commitSwitcher() {
    if (!switcherOpen) return;
    const members = memberOrder();
    const id = members[switcherIndex] ?? activeWindowId;
    closeSwitcher();
    if (!id) return;
    setActiveWindow(id);
    render();
    announce(["⌥", "Tab"], `${WINDOW_TITLES[id]} · 已聚焦`);
  }

  function dismissWindow(id, action) {
    const selected = memberOrder()[switcherIndex] ?? activeWindowId;
    const columnIndex = columns.findIndex((column) => column.windowIds.includes(id));
    if (columnIndex >= 0) {
      const column = columns[columnIndex];
      const tabIndex = column.windowIds.indexOf(id);
      column.windowIds.splice(tabIndex, 1);
      if (!column.windowIds.length) {
        columns.splice(columnIndex, 1);
      } else if (column.activeWindowId === id) {
        column.activeWindowId = column.windowIds[Math.min(tabIndex, column.windowIds.length - 1)];
      }
    }
    const detachedIndex = detached.indexOf(id);
    if (detachedIndex >= 0) detached.splice(detachedIndex, 1);
    const members = memberOrder();
    if (!columns.length) expanded = false;
    if (!members.length) {
      activeWindowId = null;
      canvasActiveId = null;
      closeSwitcher();
    } else if (!members.includes(activeWindowId)) {
      activeWindowId = members[0];
    }
    if (!columns.some((column) => column.windowIds.includes(canvasActiveId))) {
      canvasActiveId = columns[0]?.activeWindowId ?? activeWindowId;
    }
    if (switcherOpen) {
      const index = members.indexOf(selected);
      switcherIndex = index >= 0 ? index : Math.min(switcherIndex, Math.max(0, members.length - 1));
    }
    render();
    announce([], `${action === "close" ? "已关闭" : "已最小化"} ${WINDOW_TITLES[id]}`);
  }

  ALL_WINDOWS.forEach((id) => {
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
      selectWindow(id, { label: `${WINDOW_TITLES[id]} · 当前窗口` });
    });
    el.addEventListener("keydown", (event) => {
      if (event.key === "Enter" || event.key === " ") {
        event.preventDefault();
        el.click();
      }
    });

    const item = view.switcher.querySelector(`[data-switcher-id="${id}"]`);
    if (!item) return;
    item.addEventListener("click", () => {
      const index = memberOrder().indexOf(id);
      if (index < 0) return;
      switcherIndex = index;
      commitSwitcher();
    });
    item.querySelectorAll("[data-switcher-action]").forEach((button) => {
      button.addEventListener("click", (event) => {
        event.stopPropagation();
        dismissWindow(id, button.dataset.switcherAction);
      });
    });
  });

  const actions = {
    toggle: toggleCanvas,
    prev: () => focusStep(-1),
    next: () => focusStep(1),
    movePrev: () => moveActive(-1),
    moveNext: () => moveActive(1),
    width: cycleWidth,
    fullWidth: toggleFullWidth,
    tabs: toggleTabs,
    tabPrev: () => stepTab(-1),
    tabNext: () => stepTab(1),
    newWindow: addNewWindow,
    switcher: () => (switcherOpen ? closeSwitcher() : openSwitcher()),
    preset: (button) => applyPreset(Number(button.dataset.preset)),
  };

  document.querySelectorAll("[data-demo-action]").forEach((button) => {
    button.addEventListener("click", () => {
      actions[button.dataset.demoAction]?.(button);
    });
  });

  stage.addEventListener("pointerenter", () => { demoHot = true; });
  stage.addEventListener("pointerleave", () => { demoHot = false; });
  stage.addEventListener("focusin", () => { demoHot = true; });
  stage.addEventListener("focusout", () => { demoHot = false; });

  window.addEventListener("pointerdown", (event) => {
    if (!switcherOpen || view.switcher.contains(event.target)) return;
    if (event.target.closest?.('[data-demo-action="switcher"]')) return;
    closeSwitcher();
  });
  window.addEventListener("keyup", (event) => {
    if (event.key === "Alt" && switcherOpen) commitSwitcher();
  });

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
    if (event.altKey && event.shiftKey && event.code === "KeyF") {
      event.preventDefault();
      toggleFullWidth();
      return;
    }
    if (event.altKey && event.code === "KeyT") {
      event.preventDefault();
      toggleTabs();
      return;
    }
    if (event.altKey && (event.code === "Period" || event.key === ".")) {
      event.preventDefault();
      cycleWidth();
      return;
    }
    if (event.altKey && (event.key === "ArrowUp" || event.key === "ArrowDown")) {
      event.preventDefault();
      stepTab(event.key === "ArrowUp" ? -1 : 1);
      return;
    }
    if (event.altKey && event.shiftKey && (event.key === "ArrowLeft" || event.key === "ArrowRight")) {
      event.preventDefault();
      moveActive(event.key === "ArrowLeft" ? -1 : 1);
      return;
    }
    if (event.altKey && (event.key === "ArrowLeft" || event.key === "ArrowRight")) {
      event.preventDefault();
      focusStep(event.key === "ArrowLeft" ? -1 : 1);
      return;
    }
    if (event.altKey && /^Digit[1-3]$/.test(event.code)) {
      event.preventDefault();
      applyPreset(Number(event.code.slice(-1)));
      return;
    }
    if (event.altKey && event.key === "Tab") {
      event.preventDefault();
      openSwitcher(event.shiftKey ? -1 : 1);
    }
  });

  render();
  announce(["⌥", "·"], "滚动列画布 · 当前列居中");
}
