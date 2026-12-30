# 画布模式改为 Niri 式滚动列

日期：2026-12-30
状态：已确认交互，待评审

## 目标

把现有临时画布（按窗口原始大小横向排开、当前窗口居中）换成 OmniWM 的 Niri 滚动列行为：

- 全高列，宽度独立于窗口原始大小。
- 列可以合并成 tab 组：组内窗口在同一位置重叠，只切换谁在最前。
- 列宽预设、整屏宽、焦点/移动列、自动接纳新窗口。

不做：焦点描边、相机滑动动画、鼠标拖拽调宽、触控板手势、BSP、Overview、workspace bar、终端、命令面板、CLI。

## 不变的

- 仍然用 `⌥\`` 进出画布；收起行为保持（所有窗口回到当前窗口的居中位置，现有 `collapseActive`）。
- 画布外 `⌥1/2/3` 居中预设完全不动。画布激活时这两个键不生效（提示先收起画布），避免和列布局互相覆盖。
- gap 沿用 `PreferencesStore.preferences.stacked.gap`，不加新设置项。
- 布局动画沿用 `animationsEnabled` 和现有 `moveAndResize`；不做专门的相机滑动。
- 现有的屏幕外停靠 `parkedCanvasFrame` 继续用来停放滚出视野的列。
- 屏参变化时沿用现有 `canvas.clear()`。

## 数据模型

`CanvasManager.State` 从窗口数组改为列数组，列即 tab 组：

```swift
struct Column {
    var windowIDs: [Int]      // 顺序即 tab 条顺序
    var activeWindowID: Int
    var widthRatio: Double    // 占 usableFrame.width 的比例
    var previousWidthRatio: Double? // 供 ⌥⇧F 恢复
}
struct State {
    var columns: [Column]
    var cameraX: Double       // 视口左边缘在列带坐标系中的位置，单位 pt
}
```

- 单一窗口的列就是普通列（组员数 1），无 tab 条。
- 活跃列 = 含活跃窗口的列；活跃窗口始终是活跃列里的活跃 tab。
- 键仍为（Space ID, 屏幕 UUID），多屏/多 Space 各自维护。

## 布局

- 列高：
  - 普通列：`y = usableFrame.y`，`height = usableFrame.height`。
  - tab 组列（组员 > 1）：顶部让出 `tabBarHeight = 36pt`，窗口 `y = usableFrame.y + tabBarHeight`，`height = usableFrame.height - tabBarHeight`。
- 列宽：`width = usableFrame.width * widthRatio`，钳制到 `[min(240, usableFrame.width), usableFrame.width]`。
- 横向位置：按列顺序累加 `width + gap`，得到列带坐标 `slotX`；屏幕位置 `x = usableFrame.x + slotX - cameraX`。
- 组内所有窗口设成同一个列 frame（完全重叠）。
- 超出屏幕范围的列整列用 `parkedCanvasFrame` 停在屏幕边缘外（现有机制，留 5pt 在屏内）。
- 进入画布：现有画布窗口按 x 排序，每个窗口一列，`widthRatio = 0.5`，当前窗口为活跃列，`cameraX` 取能露出活跃列的最小值。
- 视口（无滑动动画）：焦点变化、列增删、宽度变化后重算 `cameraX`——活跃列在视口内就不动；否则贴边滚到完整露出活跃列（左侧超出贴左，右侧超出贴右），并钳制在 `[0, max(0, 带总宽 - usableFrame.width)]`。

## 列宽

- 画布内 `⌥.`：循环活跃列宽度 `1/3 → 1/2 → 2/3 → 1/3`（从当前值找下一个预设）。
- `⌥⇧F`：活跃列在整屏宽（1.0）和 `previousWidthRatio` 之间切换。
- 改宽只影响该列及其右侧列的位置，总宽变化后重算 `cameraX`。

## tab 组

- 重叠与置顶：切 tab 或聚焦组内任意窗口时，把 `activeWindowID` 设为该窗口，调用现有 `Window.focus()`（内部 raise + 设为 front process）；列 frame 不变。
- 从 Dock、⌘Tab、调度中心激活某个窗口时，`windowFocused` 事件把该窗口设为所在列的活跃 tab 并置顶。
- 组内切换 `⌥↑/↓`：在活跃列内循环切换活跃 tab；单窗口列无操作。
- 不做 `⌥⇧↑/↓` 组内换序；tab 顺序就是 `windowIDs` 顺序（新并入的追加到末尾）。
- 合并/拆分：
  - `⌥T` 且活跃列是普通列：与右侧相邻列合并。右邻是组则当前窗口作为 tab 加入该组并成为活跃 tab；右邻是普通列则两者组成新组，当前窗口保持活跃。没有右邻则不改，提示。
  - `⌥T` 且活跃窗口在组内：把当前 tab 拆出为独立列，放在该组右侧；组只剩 1 个窗口时自然回到普通列。
- `⌥⇧←/→`：
  - 活跃窗口在组内（组员 > 1）：把当前窗口移出组，作为独立列放到该组左/右侧紧邻位置。
  - 活跃窗口在普通列：该方向相邻列是组时，当前窗口并入该组并成为活跃 tab；相邻列是普通列时保持现有语义，与该列交换位置；该方向没有列时提示已在最左/最右。
  - 组团整体移动不在本次范围（焦点在组内时按键效果是移出当前窗口）。
- 组内窗口最小化/销毁：从组里移除；若移除的是活跃 tab，选顺序中的下一个（没有则上一个）成为活跃并 raise；组空了删掉列；活跃列删掉后由相邻列接替为活跃列。之后重算布局和 `cameraX`。
- 新窗口（画布激活期间出现、通过 `isCanvasWindow` 过滤且在画布所在 Space/屏幕）：作为新的普通列插到活跃列右侧，`widthRatio = 0.5`，成为活跃列；重算布局。
- 列排序移动：普通列之间 `⌥⇧←/→` 交换位置。
- 外部手动拖动/缩放窗口（`.windowMoved`）不处理，和现在一样。

## 快捷键

沿用现有画布导航的修饰键（`⌥⌘←/→` 切列，`⌥⇧←/→` 移动/并入/移出），只在画布激活时注册，收起时注销：

| 按键 | 行为 |
| --- | --- |
| `⌥⌘←/→` | 上一个/下一个焦点列（现有 `canvasStep`） |
| `⌥⇧←/→` | 移动/并入/移出（见上） |
| `⌥↑/↓` | 活跃列内上/下一个 tab |
| `⌥T` | 合并/拆分 tab 组 |
| `⌥.` | 循环列宽 1/3、1/2、2/3 |
| `⌥⇧F` | 整屏宽/恢复 |
| `⌥\`` | 进/出画布（现有） |

OmniWM 演示里是 `⌥←/→` 直接切焦点；pile 现有全局热键是 `⌥⌘←/→`，保留以免抢掉文本编辑的 `⌥←/→`。

## tab 条叠层

- 只给组员 > 1 的列显示；位置在列顶部 `tabBarHeight` 区域内，宽度等于列宽。
- 每列一个非激活面板，照 `FocusSwitcherPanel` 写法：`.borderless + .nonactivatingPanel`，`level = .popUpMenu`，`canJoinAllSpaces`、`fullScreenAuxiliary`、`ignoresCycle`，`acceptsFirstMouse`，不抢焦点。
- 内容：组内窗口标题横向排列，活跃 tab 高亮；点击切 tab 并 raise；标题随 `.windowTitleChanged` 刷新。
- 列滚出可见区域、列变回普通列、画布收起、切 Space、屏参变化时关闭对应面板。
- pile 自己的面板不进入画布：`WindowFilter.isCanvasCandidate` 已有 ownPID 过滤。

## 代码落点

- `Sources/Layout/CanvasManager.swift`：状态改列模型；布局、列宽、合并/拆分/移出、新窗口接入、窗口移除、applyLayout 统一处理。
- `Sources/Layout/WindowGeometry.swift`：纯计算函数——列位置、视口偏移最小滚动、宽度循环、列合并/拆分/移出结果。放这里以便单测。
- `Sources/Input/HotKeyManager.swift`：新增固定热键（tab 切换、`⌥T`、`⌥.`、`⌥⇧F`），随画布导航一起注册/注销。
- `Sources/App/AppController.swift`：接线新回调；画布内禁用 `⌥1/2/3` 预设路径；释放叠层。
- 新文件（如 `Sources/Layout/CanvasTabBar.swift`）：tab 条面板。
- `Tests/pileTests/CanvasLayoutTests.swift`：纯函数单测。

## 测试

- `WindowGeometry` 纯函数：列位置与全高/tab 顶部让位、视口最小滚动与两端钳制、列宽循环、合并/拆分/移出的列顺序与窗口归属、移除活跃 tab 后的接替选择、新窗口插入位置。
- 手动验证：进出画布、切列、移动列、合并/拆分、并入/移出、切 tab 的置顶与焦点同步、改宽后视口重算、新开窗口入列、最小化/关闭、多屏与切换 Space、收起。
- 现有 `Tests/pileTests` 里和 `canvasSlots`/`parkedCanvasFrame` 相关的测试保持通过（`parkedCanvasFrame` 不动；`canvasSlots` 如被新函数替代则同步更新）。

## 分阶段

1. 列模型：全高列、默认 1/2 宽、`⌥.` 与 `⌥⇧F`、切列/移列、最小滚动视口偏移、新窗口自动入列、收起。无 tab 组。
2. tab 组：重叠布局与 raise、`⌥T`、`⌥⇧←/→` 并入/移出、`⌥↑/↓` 切 tab。
3. tab 条叠层与细节打磨（标题刷新、滚出隐藏）。

## 风险

- 相机重排时对所有列窗口逐个 AX 设 frame，窗口多时可能卡顿，需要实测；沿用现有动画时长。
- tab 重叠依赖窗口 z-order：不同 app 窗口叠放由系统管理，切 tab 后需要 raise 活跃窗口；其他 app 被激活再切回时可能要重新 raise。
- 部分窗口有最小尺寸/固定比例，窄列下 AX 设 frame 会失败，按现有方式容忍（该窗口保持原尺寸并记录失败，不阻塞其他窗口）。
- 新窗口自动入列依赖 `WindowStore` 的创建/允许事件，时机可能晚于窗口显示；需要过滤非标准窗口。
- 调度中心/App Exposé 会显示重叠的 tab 窗口，属于实现方式的正常现象。
