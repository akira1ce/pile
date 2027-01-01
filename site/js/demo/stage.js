import { ALL_WINDOWS, STAGE, WINDOW_TITLES } from "./layouts.js";

const ICONS = {
  browse: `
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
      <circle cx="12" cy="12" r="8.5"/>
      <path d="M3.5 12h17M12 3.5c2.4 2.2 3.6 5 3.6 8.5S14.4 18.3 12 20.5C9.6 18.3 8.4 15.5 8.4 12S9.6 5.7 12 3.5Z"/>
    </svg>`,
  notes: `
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
      <path d="M6 3.5h8L19 8v12.5H6z"/>
      <path d="M14 3.5V8h5M9 12h7M9 15.5h7"/>
    </svg>`,
  files: `
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
      <path d="M3.5 7.5h6l1.8 2h9.2v9.5H3.5z"/>
      <path d="M3.5 7.5V5h6l1.8 2"/>
    </svg>`,
  new: `
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
      <rect x="4" y="5" width="16" height="14" rx="2.5"/>
      <path d="M12 9v6M9 12h6"/>
    </svg>`,
};

const APP_ICONS = {
  files: "finder",
  notes: "music",
  browse: "safari",
  new: "chrome",
};

const BODIES = {
  files: `
    <div class="demo-body demo-body--files">
      <div class="demo-sidebar">
        <span class="demo-nav-row is-active"></span>
        <span class="demo-nav-row"></span>
        <span class="demo-nav-row"></span>
        <span class="demo-nav-row"></span>
      </div>
      <div class="demo-list">
        <span class="demo-list-row"><i></i><b></b></span>
        <span class="demo-list-row"><i></i><b></b></span>
        <span class="demo-list-row"><i></i><b></b></span>
        <span class="demo-list-row"><i></i><b></b></span>
        <span class="demo-list-row"><i></i><b></b></span>
        <span class="demo-list-row"><i></i><b></b></span>
      </div>
    </div>`,
  notes: `
    <div class="demo-body demo-body--notes">
      <span class="demo-note-title"></span>
      <span class="demo-note-line" style="width: 92%"></span>
      <span class="demo-note-line" style="width: 84%"></span>
      <span class="demo-note-line" style="width: 88%"></span>
      <span class="demo-note-line" style="width: 64%"></span>
      <span class="demo-note-line" style="width: 90%"></span>
      <span class="demo-note-line" style="width: 76%"></span>
      <span class="demo-note-line" style="width: 86%"></span>
    </div>`,
  browse: `
    <div class="demo-body demo-body--browse">
      <div class="demo-toolbar">
        <span class="demo-tool-glyph"></span>
        <span class="demo-tool-glyph"></span>
        <span class="demo-address"></span>
      </div>
      <div class="demo-browse-hero"></div>
      <div class="demo-browse-row"><span></span><span></span><span></span></div>
    </div>`,
  new: `
    <div class="demo-body demo-body--notes">
      <span class="demo-note-title"></span>
      <span class="demo-note-line" style="width: 88%"></span>
      <span class="demo-note-line" style="width: 76%"></span>
      <span class="demo-note-line" style="width: 82%"></span>
      <span class="demo-note-line" style="width: 58%"></span>
    </div>`,
};

export function applyFrame(el, frame) {
  el.style.left = `${frame.x}px`;
  el.style.top = `${frame.y}px`;
  el.style.width = `${frame.w}px`;
  el.style.height = `${frame.h}px`;
}

export function setFocus(view, id) {
  ALL_WINDOWS.forEach((wid) => {
    const { el } = view.windows[wid];
    el.classList.toggle("is-focused", wid === id);
  });
}

export function buildStage(stage) {
  const canvas = stage.querySelector("[data-demo-canvas]");
  canvas.replaceChildren();

  const windows = {};
  ALL_WINDOWS.forEach((id) => {
    const el = document.createElement("div");
    el.className = `demo-window demo-window--${id}`;
    el.dataset.windowId = id;
    el.tabIndex = 0;
    el.setAttribute("role", "button");
    el.setAttribute("aria-label", `聚焦 ${WINDOW_TITLES[id]} 窗口`);
    el.innerHTML = `
      <div class="demo-titlebar">
        <span class="demo-lights"><i class="demo-traffic"></i><i class="demo-traffic"></i><i class="demo-traffic"></i></span>
        <span class="demo-title">${WINDOW_TITLES[id]}</span>
      </div>
      ${BODIES[id]}
    `;
    canvas.append(el);
    windows[id] = { id, el };
  });

  const menuBar = document.createElement("div");
  menuBar.className = "demo-menubar";
  menuBar.setAttribute("aria-hidden", "true");
  menuBar.innerHTML = `
    <span class="demo-menubar-brand">
      <img src="assets/appicon-256.png" alt="">
      <b>pile</b>
    </span>
    <span class="demo-menubar-item">文件</span>
    <span class="demo-menubar-item">编辑</span>
    <span class="demo-menubar-item">窗口</span>
    <span class="demo-menubar-item">标签</span>
    <span class="demo-menubar-item">视图</span>
    <span class="demo-menubar-spacer"></span>
    <span class="demo-menubar-status">
      <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 10a12 12 0 0 1 16 0M7 13.5a7.5 7.5 0 0 1 10 0M10 17a3 3 0 0 1 4 0"/></svg>
      <span class="demo-menubar-battery"></span>
      <span>周三 9:41</span>
    </span>`;
  canvas.append(menuBar);

  const dock = document.createElement("div");
  dock.className = "demo-dock";
  dock.setAttribute("aria-hidden", "true");
  const dockApps = [
    { icon: "finder", running: true },
    { icon: "safari", running: true },
    { icon: "chrome", running: true },
    { icon: "music", running: true },
    { icon: "photos", running: false },
    { icon: "spotify", running: false },
  ];
  dock.innerHTML = dockApps.map((app) => `
    <span class="demo-dock-icon${app.running ? " is-running" : ""}">
      <img src="assets/${app.icon}.png" alt="">
    </span>`).join("");
  canvas.append(dock);

  const switcher = document.createElement("div");
  switcher.className = "demo-switcher";
  switcher.setAttribute("aria-hidden", "true");
  switcher.innerHTML = `
    ${ALL_WINDOWS.map((id) => `
      <div class="demo-switcher-item" role="button" data-switcher-id="${id}" aria-label="切换到 ${WINDOW_TITLES[id]}">
        <span class="demo-switcher-actions">
          <button type="button" class="demo-switcher-action demo-switcher-action--close" data-switcher-action="close" aria-label="关闭窗口" title="关闭窗口">
            <svg viewBox="0 0 10 10" width="6" height="6" aria-hidden="true"><path d="M2 2l6 6M8 2L2 8" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"/></svg>
          </button>
          <button type="button" class="demo-switcher-action demo-switcher-action--minimize" data-switcher-action="minimize" aria-label="最小化窗口" title="最小化窗口">
            <svg viewBox="0 0 10 10" width="6" height="6" aria-hidden="true"><path d="M2 5h6" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"/></svg>
          </button>
        </span>
        <span class="demo-switcher-icon"><img src="assets/${APP_ICONS[id]}.png" alt=""></span>
        <span class="demo-switcher-caption">${WINDOW_TITLES[id]}</span>
      </div>`).join("")}
  `;
  canvas.append(switcher);

  const switcherWidth = switcher.offsetWidth;
  const switcherHeight = switcher.offsetHeight;
  switcher.style.left = `${(STAGE.width - switcherWidth) / 2}px`;
  switcher.style.top = `${(STAGE.height - switcherHeight) / 2}px`;

  const hud = document.createElement("div");
  hud.className = "demo-hud";
  hud.innerHTML = `
    <div class="demo-hud-inner">
      <span class="demo-keys"></span>
      <span class="demo-hud-label"></span>
    </div>
  `;
  canvas.append(hud);

  return {
    stage,
    canvas,
    windows,
    switcher,
    switcherItems: Array.from(switcher.querySelectorAll(".demo-switcher-item")),
    hud,
    hudInner: hud.querySelector(".demo-hud-inner"),
    hudKeys: hud.querySelector(".demo-keys"),
    hudLabel: hud.querySelector(".demo-hud-label"),
  };
}

export function setSwitcherOpen(view, open) {
  view.switcher.classList.toggle("is-open", open);
  view.switcher.setAttribute("aria-hidden", String(!open));
}

export function setSwitcherSelection(view, id) {
  view.switcherItems.forEach((item) => {
    item.classList.toggle("is-selected", item.dataset.switcherId === id);
  });
}

export function fitStage(stage) {
  const update = () => {
    stage.style.setProperty("--stage-scale", String(stage.clientWidth / STAGE.width));
  };
  update();
  new ResizeObserver(update).observe(stage);
}
