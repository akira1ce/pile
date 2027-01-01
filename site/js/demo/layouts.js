export const STAGE = { width: 1200, height: 720 };
export const MENU_BAR_HEIGHT = 28;
export const DOCK_HEIGHT = 62;

export const GAP = 12;
export const TAB_BAR_HEIGHT = 36;
export const HEIGHT_RATIO = 0.95;
export const FULL_WIDTH_RATIO = 0.95;
export const MIN_COLUMN_WIDTH = 240;
export const DEFAULT_WIDTH_RATIO = 0.5;
export const WIDTH_PRESETS = [1 / 3, 0.5, 2 / 3];

/** Initial left-to-right window order. */
export const WINDOW_ORDER = ["files", "notes", "browse"];

/** All windows the demo can show; "new" starts outside the canvas and joins on demand. */
export const ALL_WINDOWS = ["files", "notes", "browse", "new"];

export const WINDOW_TITLES = {
  files: "文件",
  notes: "音乐",
  browse: "浏览",
  new: "新窗口",
};

export const INITIAL_SIZES = {
  files: { w: 430, h: 320 },
  notes: { w: 390, h: 290 },
  browse: { w: 470, h: 330 },
  new: { w: 400, h: 300 },
};

export const PRESETS = {
  1: { w: 420, h: 310 },
  2: { w: 520, h: 370 },
  3: { w: 640, h: 440 },
};

export function columnWidth(ratio) {
  const raw = STAGE.width * Math.min(Math.max(ratio, 0), 1);
  return Math.min(STAGE.width, Math.max(MIN_COLUMN_WIDTH, raw));
}

/**
 * Full-height scrolling column layout. Every window in a column shares the same frame;
 * tab groups give up the top strip to the tab bar.
 */
export function columnLayout(columns, activeWindowId) {
  const usableTop = MENU_BAR_HEIGHT + 8;
  const usableBottom = STAGE.height - DOCK_HEIGHT - 6;
  const usableHeight = usableBottom - usableTop;
  const blockHeight = Math.round(usableHeight * HEIGHT_RATIO);
  const blockY = Math.round(usableTop + (usableHeight - blockHeight) / 2);
  const widths = columns.map((column) => Math.round(columnWidth(column.widthRatio)));
  const slots = [];
  let cursor = 0;
  columns.forEach((column, index) => {
    slots[index] = cursor;
    cursor += widths[index] + GAP;
  });
  let activeIndex = columns.findIndex((column) => column.windowIds.includes(activeWindowId));
  if (activeIndex < 0) activeIndex = 0;
  const cameraX = slots[activeIndex] + widths[activeIndex] / 2 - STAGE.width / 2;

  return columns.map((column, index) => {
    const x = Math.round(slots[index] - cameraX);
    const isGroup = column.windowIds.length > 1;
    const topInset = isGroup ? TAB_BAR_HEIGHT : 0;
    return {
      x,
      width: widths[index],
      windowFrame: {
        x,
        y: blockY + topInset,
        w: widths[index],
        h: blockHeight - topInset,
      },
      tabBarFrame: isGroup
        ? { x: x + 2, y: blockY + 2, w: widths[index] - 4, h: TAB_BAR_HEIGHT - 4 }
        : null,
    };
  });
}

export function centeredFrame({ w, h }) {
  const usableTop = MENU_BAR_HEIGHT + 8;
  const usableBottom = STAGE.height - DOCK_HEIGHT - 6;
  return {
    x: (STAGE.width - w) / 2,
    y: Math.round(usableTop + (usableBottom - usableTop - h) / 2),
    w,
    h,
  };
}

export function stackedFrames(sizes, active) {
  const frame = centeredFrame(sizes[active]);
  return Object.fromEntries(ALL_WINDOWS.map((id) => [id, { ...frame }]));
}
