# Hammerspoon2 窗口核心复刻

> 分支：refactor
> 上游：Hammerspoon 2.0.0-rc.2，源码提交 9b63bcc
> 许可证：Hammerspoon2 为 MIT；直接移植的源码文件已保留来源说明，许可证副本见 docs/refactor/Hammerspoon2-LICENSE.txt。

## 目标

以 Hammerspoon2 的 WindowStore 和窗口操作为行为基准，完整替换 pile 原来的 AccessibilityWindowService。功能范围保持不变：

- 预设与居中；
- 画布展开、收起、切换；
- 当前桌面可见窗口列表与 Option+Tab 浮窗；
- 浮窗关闭、最小化窗口；
- 跟踪激活/焦点变化，展开态自动把当前窗口移到画布中央；
- 复用现有 Carbon 快捷键、Option+Tab 输入层、设置、更新和构建脚本。

“1:1”限定在本项目实际使用的窗口语义和内部依赖，不复刻 Hammerspoon 的 JS API、Spoon、配置系统或未使用模块。

## 最终结构

### 窗口仓库与 AX

| 文件 | 来源与职责 |
| --- | --- |
| Sources/WindowSystem/WindowStore/WindowStore.swift | 唯一窗口仓库；维护状态、焦点和事件 |
| Sources/WindowSystem/WindowStore/AXAppWorker.swift | 每个应用独立的串行 AX 工作队列与通知监听 |
| Sources/WindowSystem/WindowStore/AXEventThread.swift | AX 事件专用 run loop |
| Sources/WindowSystem/WindowStore/WindowStoreInbox.swift | worker 到主线程的有序事件队列 |
| Sources/WindowSystem/WindowStore/WindowServerSnapshot.swift | CGWindowList、SkyLight owner 与离屏窗口探测 |
| Sources/WindowSystem/RunningApplicationsMonitor.swift | 应用出现、退出和激活策略变化 |
| Sources/WindowSystem/HSSkyLight.swift | 真实 Space、窗口所属 Space 的运行时私有 API 封装 |
| Sources/WindowSystem/AXMessagingTimeout.swift | AX 请求超时边界 |
| Sources/WindowSystem/WindowScreens.swift | 当前 Space 集合、屏幕坐标转换和前台顺序 |
| Sources/WindowSystem/WindowState.swift | 可见、当前 Space、焦点等派生状态和事件顺序 |
| Sources/WindowSystem/WindowFilter.swift | pile 所需的最小 WindowFilter：visible、currentSpace、标准窗口和排序 |

### 窗口对象

Sources/WindowSystem/Window.swift 只保留 pile 实际使用的能力：

- 稳定 CGWindowID；
- moveAndResize；
- minimize、unminimize、close；
- focus、raise、becomeMain；
- 动画期间读取目标 frame。

操作直接映射 HSWindow：

- 帧写入使用 UIElement+Frame 的 size -> position -> size；
- 动画和直接写入都处理 AXEnhancedUserInterface；
- minimize 先结束动画再写 AXMinimized；
- close 先按 AXCloseButton，再回退 AXCancel；
- focus 使用与 Hammerspoon2 相同的 SkyLight 激活/key-window 思路，并保留 AX 回退。

## 核心语义

当前桌面可见窗口必须同时满足：

1. 状态为 AXStandardWindow；最小化或隐藏时按 Hammerspoon2 的 subrole 保留规则判断；
2. isMinimized 为 false；
3. 所属应用未隐藏；
4. 窗口所属 Space 出现在当前显示的各屏 Space 并集里。

pile 继续排除自身进程设置的窗口，避免设置窗出现在画布和切换器中。

判定不使用窗口 frame 是否落在某个屏幕坐标范围内。因此只要窗口属于当前 Space，即使已被画布移动到屏幕外，仍然可见、仍在列表中。

排序沿用 Hammerspoon2：

- focusedLast；
- focused；
- createdLast；
- created。

pile 默认使用 focusedLast。

## 统一数据流

- 预设/居中：WindowStore.focusedWindow -> Window.moveAndResize。
- 画布展开：WindowFilter.windows -> WindowStore 中的 Window 对象 -> Window.moveAndResize。
- 画布状态：按真实 SpaceID + 屏幕 UUID 保存，不再计算窗口签名，也不再通过 200ms 延迟猜桌面。
- 画布收起：按 state.activeWindowID 取当前 Window，使用实时 frame 计算居中尺寸，并在收起后重新聚焦该窗口。
- 画布切换与外部激活：订阅 WindowStore.Change；激活画布成员时移动整组，确保当前成员居中；未处于展开画布时，把激活窗口按原尺寸在所在屏幕居中。
- 画布顺序：画布状态保持物理从左到右顺序；⌥⇧←/→ 交换当前窗口与相邻成员；展开画布时的 Option+Tab 列表直接使用同一顺序。
- 新窗口：画布展开期间创建的可见标准窗口追加到对应 Space 的右端；若新窗口获得焦点，则成为 active 并居中。初始收集与新窗口插入统一要求普通标题栏和 WindowServer layer 0，避免菜单栏浮窗进入画布。
- 激活策略：焦点变化只驱动展开画布成员重排；没有画布或聚焦到非成员时，不再自动移动窗口。
- 屏幕内停放：逻辑 frame 与所有显示器都不相交时，不直接写入远距离坐标，而是在整个显示区域边缘保留 10pt；逻辑顺序和切换列表不变。
- 窗口切换：WindowFilter.windows 直接生成列表；WindowStore 的关闭、最小化、隐藏和 Space 事件驱动列表更新。
- 关闭/最小化：只调用 Window.close / Window.minimize，由 AX 通知回流刷新，不手工从缓存删除。

## 已删除的旧实现

- Sources/WindowSystem/AccessibilityWindowService.swift
- Sources/WindowSystem/WindowIdentity.swift
- Sources/WindowSystem/WindowAnimation.swift
- Sources/Layout/WindowFocusObserver.swift
- Sources/Layout/LayoutCoordinator.swift
- windowsBySignature 和 activeSignatureByScreen；
- 按屏幕标签和 frame 接近程度匹配窗口的逻辑；
- 跨 Space 的签名重叠猜测和 200ms 延迟。

## 保留不动

- Sources/Input/HotKeyManager.swift；
- Sources/Input/OptionTabMonitor.swift；
- Sources/Features/FocusSwitcher/FocusSwitcherView.swift；
- Sources/Features/Settings/；
- Sources/Features/Onboarding/；
- Sources/Features/Updates/；
- Scripts/、site/ 和发布配置。

## 明确跳过

- Lua、JavaScriptCore、JSValue、Spoon 和配置系统；
- HSAXElement 的完整调试与参数化属性 API；
- 完整 HSApplication、HSScreen、HSSpace 公共模型；
- hs.windowfilter 的完整规则 DSL、区域/标题过滤、方向邻窗和 Mission Control；
- 窗口截图、全屏切换、高亮、平铺和独立布局模块；
- 动态热键注册 API。

## 已完成验证

- swift build 通过。
- swift test 通过，11 个状态、过滤与画布交互测试覆盖：
  - 当前 Space 的屏幕外窗口仍可见；
  - 其它 Space 的可见窗口被排除；
  - 最小化与隐藏窗口不作为 visible；
  - 非标准窗口被排除；
  - pile 自身窗口被排除；
  - 最小化已聚焦窗口时事件顺序与 Hammerspoon2 一致；
  - 画布排版使用指定的激活窗口索引；
  - 画布窗口可以左右移动，并在边界停止；
  - Option+Tab 从当前窗口在画布物理顺序中的位置开始选择；
  - 完全离开显示区域的画布窗口在显示区域边缘保留 10pt，部分可见窗口保持原位置。
  - 自动居中会排除全屏、最小化、非标准和 pile 自身窗口。
- 使用 PILE_SIGN_IDENTITY 覆盖值可完成 debug app bundle 打包验证。
- 已在真实桌面确认：画布激活窗口左右重排、非展开态激活居中、同一应用多窗口收起保持当前窗口。

## 仍需手动验证

以下行为依赖本机辅助功能权限和真实应用窗口，需在 GUI 环境逐项检查：

- 预设 1 至 5 与动画开关；
- 单屏和多屏画布展开、收起、左右切换；
- 画布移出屏幕后仍在 Option+Tab 列表；
- Option+Tab 聚焦、关闭、最小化以及列表即时更新；
- 多屏和跨 Space 下点击窗口、Dock、URL 唤起后的激活居中；
- 跨 Space 切走再切回画布恢复；
- Chromium/Electron 的 frame 写入与 AXEnhancedUserInterface 恢复；
- 隐藏应用、退出应用、睡眠唤醒后的仓库一致性。

## 风险

- HSSkyLight 依赖 macOS 私有符号。所有符号在运行时解析；缺失时退化为无法判断 Space，而不是启动崩溃。若 Apple 改变签名，仍需随系统版本适配。
- AXSwift 固定在 Hammerspoon2 使用的提交 db392c6，升级系统后应重新跑窗口边界用例。
- GUI 操作和真实 Space 切换未在本次自动验证中执行。

