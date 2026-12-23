export const STAGE = { width: 1200, height: 720 };

/** Left-to-right canvas order and switcher order. */
export const WINDOW_ORDER = ["files", "notes", "browse"];

export const WINDOW_TITLES = {
  files: "文件",
  notes: "笔记",
  browse: "浏览",
};

export const INITIAL_SIZES = {
  files: { w: 430, h: 320 },
  notes: { w: 390, h: 290 },
  browse: { w: 470, h: 330 },
};

export const PRESETS = {
  1: { w: 420, h: 310 },
  2: { w: 520, h: 370 },
  3: { w: 640, h: 440 },
};

export const GAP = 52;

export function canvasFrames(sizes, active) {
  const activeIndex = WINDOW_ORDER.indexOf(active);
  const activeWidth = sizes[active].w;
  const centerX = STAGE.width / 2;
  const frames = {};
  let cursor = 0;

  WINDOW_ORDER.forEach((id, index) => {
    if (index > 0) cursor += GAP;
    frames[id] = {
      x: cursor,
      y: (STAGE.height - sizes[id].h) / 2,
      w: sizes[id].w,
      h: sizes[id].h,
    };
    cursor += sizes[id].w;
  });

  const activeLeft = frames[active].x;
  const activeCenter = activeLeft + activeWidth / 2;
  const offset = centerX - activeCenter;

  WINDOW_ORDER.forEach((id) => {
    frames[id].x += offset;
  });

  return frames;
}

export function stackedFrames(sizes, active) {
  const { w, h } = sizes[active];
  return Object.fromEntries(
    WINDOW_ORDER.map((id) => [id, {
      x: (STAGE.width - w) / 2,
      y: (STAGE.height - h) / 2,
      w,
      h,
    }])
  );
}
