<div align="center">

<img src="icon/macos/AppIcon256.png" width="128" alt="pile" />

# pile

**一个安静的 macOS 菜单栏窗口工具，用来居中、排列和切换当前桌面的窗口。**

Swift 6 · SwiftPM · AppKit + SwiftUI · macOS 26+

[![Platform](https://img.shields.io/badge/platform-macOS%2026%2B-blue?logo=apple)](#安装)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](Package.swift)

[English](README.md) · [简体中文](README.zh-CN.md)

</div>

## 能做什么

- **居中** — 激活标准窗口时自动居中，也可以用最多五组屏幕比例预设调整并居中当前窗口；在画布中按预设会把当前窗口移出画布并居中。
- **滚动列画布** — 把当前桌面展开成全高的横向滚动列，当前列居中；列宽可在 1/3、1/2、2/3 间循环或切换整屏宽，可以把列合并成重叠标签组，也可以把窗口并入或移出标签组。新窗口入列默认关闭，可在设置中开启；收起画布后重新展开即可重新收集当前桌面窗口。
- **窗口切换** — 按住修饰键再按 Tab，直接选择当前桌面的全部可见窗口；展开画布时画布窗口按列顺序排在最前，移出画布或未入列的窗口也会立即出现在列表中。
- **操作提示** — 每次快捷键或画布操作后，屏幕底部会弹出一条小提示，显示快捷键和结果；已在最左/最右列、当前只有一列等边界情况也会提示。
- **原生体验** — 无 Dock 图标，支持自定义修饰键、多显示器与桌面、可调动画、登录时启动，以及基于 Sparkle 的应用内更新。

所有快捷键共用设置中的修饰键，默认为 **Option**，也可以切换为 Control 或 Shift。

## 快捷键

| 快捷键 | 作用 |
| --- | --- |
| `⌥ + 1–5` | 把当前窗口调整并居中到对应预设尺寸；画布中会先把当前窗口移出画布 |
| `⌥ + ·` | 把当前桌面展开或收起为滚动列画布 |
| `⌥ + ⌘ + ← / →` | 画布展开时切换到上一个或下一个列 |
| `⌥ + ⇧ + ← / →` | 画布展开时移动列、并入相邻标签组，或把当前标签移出 |
| `⌥ + ↑ / ↓` | 在当前标签组内切换标签 |
| `⌥ + T` | 把当前列与右侧列合并为标签组，或把当前标签拆出 |
| `⌥ + .` | 在当前列的 1/3、1/2、2/3 宽度间循环 |
| `⌥ + ⇧ + F` | 在当前列整屏宽（95%）与原列宽之间切换 |
| `⌥ + Tab` | 打开窗口切换器 |

切换器打开后，Tab 和方向键移动选择；Return 或松开修饰键切换到所选窗口；Esc 或点击外部取消。鼠标悬停在窗口上会显示关闭和最小化按钮。

居中与画布操作需要当前有聚焦的标准窗口，并先关闭 pile 设置窗口。切换器在空桌面上也可以使用。

## 安装

1. 从 [GitHub Releases](https://github.com/akira1ce/pile/releases) 下载最新版本。
2. 把 `pile.app` 放进「应用程序」。当前构建尚未经过公证，首次启动可能需要右键点击 pile 并选择「打开」。
3. 按引导在「系统设置 → 隐私与安全性 → 辅助功能」中授权。
4. 关闭设置窗口后即可使用快捷键。

窗口信息与偏好只保存在本机。启用更新检查时，Sparkle 会通过 HTTPS 读取已签名的更新源；应用不会收集窗口内容。

## 开发

需要 macOS 26、Xcode 26 与 Swift 6。

```bash
swift build
swift test
./Scripts/build-app.sh debug
open build/pile.app
```

打包、签名和发布流程见 [发布手册](docs/releasing.md)。

## 目录结构

```text
Sources/
├─ App/
│  ├─ main.swift                       # NSApplication 启动入口
│  └─ AppController.swift              # 生命周期、菜单、权限、快捷键与功能协调
├─ Layout/
│  ├─ CanvasManager.swift              # 按 Space 保存的列状态、布局、标签与切换
│  ├─ CanvasTabBar.swift               # 标签组顶部的非激活标签条面板
│  └─ WindowGeometry.swift             # 预设、屏幕几何与列布局计算
├─ WindowSystem/
│  ├─ Window.swift                     # 稳定 ID 模型，以及移动、缩放、聚焦、关闭和最小化
│  ├─ WindowFilter.swift               # 可见/当前 Space 过滤与自动居中资格判断
│  ├─ WindowState.swift                # 可见性、Space、焦点与有序变更事件
│  ├─ WindowAnimator.swift             # 共享 AX 帧动画与 AXEnhancedUserInterface 抑制
│  ├─ WindowScreens.swift              # 当前 Space 与屏幕坐标辅助
│  ├─ WindowSystem.swift               # 启动、权限检查与 AX 请求初始化
│  ├─ RunningApplicationsMonitor.swift # 应用启动、退出与激活策略事件
│  ├─ RunningApplicationPID.swift      # 运行应用的可靠 PID 解析
│  ├─ HSSkyLight.swift                 # 运行时加载 Space 元数据与归属查询
│  ├─ WindowStore/
│  │  ├─ WindowStore.swift             # 唯一窗口来源、状态更新与订阅
│  │  ├─ WindowStoreInbox.swift        # worker 到主线程的有序事件交接
│  │  ├─ AXAppWorker.swift             # 按应用的 AX 队列、观察者与窗口读取
│  │  ├─ AXEventThread.swift           # 专用辅助功能通知 run loop
│  │  └─ WindowServerSnapshot.swift    # CGWindowList 顺序、归属与离屏发现
│  ├─ UIElement+Frame.swift            # 跨屏幕 size → position → size 写入
│  ├─ AXSelfRequestGuard.swift         # 将 pile 自身进程的 AX 请求限制在主线程
│  ├─ AXMessagingTimeout.swift         # 有界的辅助功能请求超时
│  ├─ OwnWindowNotifier.swift          # pile 自身窗口的 AX 等效通知
│  ├─ WindowRole.swift                 # 窗口 role/subrole 归一化
│  └─ WindowLogging.swift              # 窗口核心 OSLog 辅助
├─ Input/
│  ├─ HotKeyManager.swift              # 预设与画布切换的 Carbon 快捷键
│  └─ OptionTabMonitor.swift           # 按住切换与外部点击取消的会话事件监听
└─ Features/
   ├─ FocusSwitcher/
   │  ├─ FocusSwitcher.swift           # 切换器控制器、实时列表与非激活面板
   │  └─ FocusSwitcherView.swift       # 窗口条、悬停按钮与关闭/最小化操作
   ├─ Settings/
   │  ├─ SettingsView.swift            # 偏好设置界面
   │  ├─ PreferencesStore.swift        # 偏好持久化与校验
   │  └─ LaunchAtLogin.swift           # SMAppService 登录项
   ├─ Onboarding/
   │  └─ PermissionOnboardingView.swift # 辅助功能权限引导
   └─ Updates/
      └─ UpdateController.swift       # Sparkle 生命周期与更新菜单集成
Tests/
└─ pileTests/
   └─ WindowStateTests.swift           # 可见性、过滤、激活与布局回归
```

## 已知限制

- 画布和切换器只包含可见的标准窗口；最小化、全屏与非标准窗口不会出现。
- 画布仅支持横向展开；列高占可用高度的 95%，整屏宽为可用宽度的 95%。部分应用会限制自身窗口尺寸，或拒绝把窗口移到屏幕外。
- 个别应用可能拒绝 Accessibility 调整、最小化或关闭操作，pile 会保持其原状。

## 支持 MAOMAO 🐱

pile 是免费开源的。如果它让桌面清爽了一点，可以请我的猫 MAOMAO 吃个罐头 🐱。

点个 Star、分享给朋友或提 issue 也一样开心。

<p>
  <img src="site/assets/support-alipay.jpg" width="220" alt="支付宝收款码">
  <img src="site/assets/support-wechat.jpg" width="220" alt="微信收款码">
</p>

备注可以留 GitHub 昵称，方便我写进名单。支持者名单持续更新在[官网支持区](https://akira1ce.github.io/pile/#support)。

## 鸣谢

- [Hammerspoon 2](https://github.com/Hammerspoon/hammerspoon) — pile 的窗口仓库与 Accessibility 窗口操作基于 Hammerspoon 2 的窗口核心（MIT）移植，相关文件保留来源说明与许可证副本 [docs/refactor/Hammerspoon2-LICENSE.txt](docs/refactor/Hammerspoon2-LICENSE.txt)。
- [OmniWM](https://github.com/OmniNull/OmniWM) — Niri 风格滚动列、列宽预设、整屏宽切换与标签组的交互设计参考了 OmniWM 的设计与思路，pile 独立重写实现，未复制其代码。
