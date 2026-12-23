对，当前很多边界问题都源于：我们只复刻了 Hammerspoon 的零散技巧（阿克曼 `setFrame` 三步、focusedWindowChanged 监听），没有把它真正完整的窗口层搬过来，导致窗口生命周期、Space 归属、列表刷新这些全靠自己打补丁。

按依赖关系，需要复刻的核心模块如下（均指复刻逻辑到 Swift，不是搬 Lua/C 代码）：

## P0：必须复刻的核心

### 1. `hs.axuielement` 的 AX 封装与观察者层

我们目前 `AccessibilityWindowService` + `WindowFocusObserver` 只覆盖了一小部分，需要补齐：

- AXUIElement 属性读取/写入、action、messaging timeout
- 每个应用一个 `AXObserver`
- 窗口级通知：
  - `AXFocusedWindowChanged`
  - `AXWindowCreated`
  - `AXUIElementDestroyed`
  - `AXWindowMiniaturized` / `AXWindowDeminiaturized`
  - `AXWindowMoved` / `AXWindowResized`
  - `AXWindowHidden` / `AXWindowUnhidden`（或应用隐藏/取消隐藏）
- 应用级激活/退出/隐藏通知
- Observer 生命周期：应用退出后自动清理、重复注册去重

这是所有上层模块的基础，没有它就无法实时维护窗口列表。

### 2. `hs.application` 的应用监听能力

Hammerspoon 的 `hs.window.filter` 依赖应用事件来维护窗口：

- 应用启动、退出
- 应用激活/取消激活
- 应用隐藏/取消隐藏（`Cmd+H`）
- 进程 PID 与应用对象映射

我们目前只有 `NSWorkspace.didActivateApplicationNotification`，缺启动/退出/隐藏事件，导致窗口关闭、应用退出、隐藏应用后列表不会及时更新。

### 3. Space 归属管理（`hs.window.filter` 的 `currentSpace` 底层能力，对应 `hs.spaces` 相关逻辑）

需要复刻的是：

- 查询当前活跃 Space（多显示器时注意「Displays have separate Spaces」的并集语义）
- 查询窗口属于哪些 Space（窗口 → Space IDs）
- 查询某 Space 的所有窗口
- 监听 Space 切换并刷新窗口归属
- 处理 minimized / hidden 窗口的归属规则（Hammerspoon 里它们视为属于所有 Space）

这能直接解决第二个问题：不需要再用 200ms 延迟 + 窗口签名重叠去猜桌面，画布状态可以直接按真实 Space ID 保存和恢复，跨桌面 Dock 激活时也能准确知道窗口在哪个 Space、当前聚焦的是谁。

### 4. `hs.window` 窗口模型与操作

需要把窗口对象完整化：

- 稳定窗口标识：使用 `CGWindowID`，不要用 `pid:title:frame` 动态拼 ID
- 窗口属性：
  - title、processID、app
  - frame / size / position
  - role / subrole / `isStandard`
  - `isMinimized`、`isFullScreen`、隐藏状态
  - `isVisible`（注意：Hammerspoon 的 visible 不等于窗口在屏幕坐标内）
  - 所属 screen、所属 Space / `currentSpace`
- 窗口枚举：
  - `allWindows` / `visibleWindows` / `orderedWindows` / `focusedWindow`
  - CGWindowList 与 AXUIElement 的匹配逻辑
- 窗口操作：
  - focus / raise / close / minimize / unminimize
  - `_setFrame` 三步 size → position → size，临时关闭 `AXEnhancedUserInterface`
  - 我们已有的 `setFrame`、verify、settle 可以保留，但窗口抽象要补全

### 5. `hs.window.filter` 窗口过滤器引擎

这是最关键的模块，建议 1:1 复刻它的核心模型：

- 默认过滤器：
  - `visible = true`
  - `currentSpace = true`
  - 过滤非标准窗口、忽略列表
- 支持字段：
  - `visible` / `currentSpace`
  - `allowOversized`
  - `rejectRoles`
  - `sortByWindowLevel`
  - 按应用 override filter
  - 按屏幕 regions（如果后续需要）
- 实时窗口列表缓存：
  - `windows` 集合随窗口事件动态增删改
  - 关闭/最小化/隐藏/退出应用时立刻剔除
  - 恢复/重开时加入
- 事件订阅：
  - `windowCreated`
  - `windowDestroyed`
  - `windowMoved`
  - `windowResized`
  - `windowMinimized` / `windowUnminimized`
  - `windowFullscreened` / `windowUnfullscreened`
  - `windowFocused`
  - `windowVisible` / `windowNotVisible`
  - `windowInCurrentSpace` / `windowNotInCurrentSpace`
  - `windowAllowed`
  - 应用激活/隐藏/退出相关事件
- 主动刷新：
  - `getWindows()`
  - `forceRefresh()`
  - pause/resume/订阅回调

我们需要的就是你举的那种用法：

```swift
let wf = WindowFilter(visible: true, currentSpace: true)
let windows = wf.getWindows()
```

它应该直接作为 Option+Tab、画布、桌面恢复的统一窗口来源，而不是另建一份 `windowsBySignature` 缓存后不维护。

---

## P1：建议一起复刻或借鉴的部分

### 6. `hs.window.filter` 的焦点/切换器数据流

Option+Tab 列表和画布窗口应来自同一个 filter 实例/窗口仓库：

- 画布展开时，画布窗口仍在 `currentSpace` 中，即使坐标在屏幕外也属于 filter 的 `currentSpace` 窗口
- 窗口关闭/最小化事件到达时，filter 自动更新，切换器打开时自然是新列表
- 切换器内 close/minimize 成功后也由 AX 通知回流到 filter，不需要手写 `removeItem` 之外的缓存清理

这块不需要复刻 `hs.window.switcher` 的 UI，只需要复刻它的“从 filter 实时取窗口列表”的数据流。

### 7. 窗口操作的重试/校验逻辑

`hs.window` 里除了 `_setFrame`，还有对不支持/失败窗口的处理、校验、必要时 fallback。我们目前已有 verify/settle，可以选择性补齐：

- `setFrame` 失败后的重试策略
- `AXEnhancedUserInterface` 恢复的异常处理
- 应用无响应 timeout 的统一管理（Hammerspoon 有全局 `hs.window.timeout` 思路）

### 8. 多显示器/坐标系统处理（可参考，不必全搬）

Hammerspoon 的 `hs.screen` / `hs.geometry` 对多屏坐标、visibleFrame、翻转坐标处理比较完整。我们现有 `ScreenGeometry` 基本够用，但如果后续多屏仍有问题，可以对照复刻这部分，暂列低优先级。

---

## 不需要复刻的部分

- Lua API / 配置系统 / Spoon 机制
- `hs.window.highlight`、`hs.window.tiling`、`hs.window.layout` 等独立功能
- `hs.window.switcher` 的具体 UI 实现（保留我们自己的 SwiftUI 面板）
- Hotkey 注册、菜单栏、Sparkle 更新等 pile 已有模块

---
