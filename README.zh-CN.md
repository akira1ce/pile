<div align="center">

<img src="icon/macos/AppIcon256.png" width="128" alt="pile" />

# pile

**四个快捷键，把当前桌面的窗口摆整齐 —— 居中、画布展开、画布切换、窗口切换**

Swift 6 · SwiftPM · AppKit + SwiftUI · macOS 26+

[![Platform](https://img.shields.io/badge/platform-macOS%2026%2B-blue?logo=apple)](#构建与运行)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](Package.swift)
[![UI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-0A84FF)](#架构)

[English](README.md) · [简体中文](README.zh-CN.md)

</div>

## 功能

- 🎯 **居中预设** — 用同一个修饰键加数字键，把聚焦窗口居中到预设尺寸。默认三个、最多五个，宽高按屏幕百分比调节
- 🗂 **横向画布展开** — `⌥ + ·` 把当前桌面的可见标准窗口居中摞成一叠，再按设定间距横向排成画布，并保留各自尺寸；当前窗口居中，其余窗口向两侧延伸，可以移出屏幕。再按一次按当前窗口尺寸收起
- ↔️ **画布切换** — 展开状态下按 `⌥ + ⌘ + ← / →` 把上一个/下一个窗口滑到屏幕中央并聚焦，连按时平滑续动；点击窗口、Dock、URL 跳转或 `⌥ + Tab` 激活画布窗口时也会自动居中
- ⇥ **窗口切换器** — 按住修饰键再按 Tab，屏幕中央弹出横向窗口条，直接选目标而不是顺序轮切；画布展开时列表包含被移到屏幕外的画布窗口，选中后自动居中；悬停显示关闭 / 最小化按钮，容器使用 Liquid Glass
- 🖥 **菜单栏常驻** — 无 Dock 图标、无主窗口；菜单里可触发所有动作、查看当前状态、打开设置
- ⌨️ **可配置快捷键** — 所有快捷键共用一个修饰键（⌥ / ⌃ / ⇧），默认 ⌥，修改后立即重新注册
- 🚀 **登录时启动** — 基于 `SMAppService`，可在设置里开关；作为登录项启动时安静地待在菜单栏
- ⬆️ **应用内更新** — 基于 Sparkle 检查 GitHub 新版本，查看说明后确认下载、安装并重启；可在「关于 pile」关闭自动检查
- 🖥 **多显示器与多桌面** — 窗口列表跟随当前显示的 Space；画布状态按真实 Space ID 保存，切回已展开的桌面会恢复画布切换，其它桌面互不影响
- ✨ **平滑动画** — 窗口位置与尺寸统一通过三步 `setFrame` 平滑过渡，可在设置中关闭
- 🧭 **首次引导** — 首次启动引导授权辅助功能；官网提供可交互的快捷键演示

### 快捷键

所有快捷键共用设置里的修饰键（默认 ⌥）。

| 快捷键 | 作用 |
| --- | --- |
| `⌥ + 1–5` | 把聚焦窗口居中到对应预设尺寸 |
| `⌥ + ·` | 把当前桌面的窗口收起 / 展开为横向画布 |
| `⌥ + ⌘ + ← / →` | 画布展开时把上一个 / 下一个窗口移到中央并聚焦 |
| `⌥ + Tab` | 打开窗口切换器，选择要切换到的窗口 |

窗口切换器打开后：

| 操作 | 作用 |
| --- | --- |
| 按住 `⌥` 连按 `Tab` / `⇧ + Tab` | 向后 / 向前移动高亮 |
| `←` / `→` | 移动高亮 |
| `Return` | 切换到高亮窗口 |
| `Esc` | 取消 |
| 松开 `⌥` | 切换到高亮窗口 |
| 点击图标 | 切换到该窗口 |
| 左键点击切换器外部 | 取消切换；点击仍正常作用于下方窗口 |

> 居中、画布操作需要有一个聚焦的标准窗口，且设置窗口已关闭；`⌥⌘←/→` 只在画布展开时注册；`⌥ + Tab` 没有这个限制，桌面无聚焦窗口时也能使用。

## 构建与运行

需要 **macOS 26+** 与 **Xcode 26+**（Swift 6）。

```bash
# 首次发布时执行一次：在登录钥匙串创建 Sparkle 更新密钥
./Scripts/setup-updates.sh

# 调试构建，产物在 build/pile.app
./Scripts/build-app.sh debug
open build/pile.app

# Release 构建
./Scripts/build-app.sh release
```

也可以直接用 SwiftPM：

```bash
swift build
```

### 打包 DMG

```bash
./Scripts/build-dmg.sh
# 输出 build/pile-<version>.dmg
```

脚本会构建 Release 应用、生成拖拽安装布局，并默认使用固定的 Apple Development 证书签名。构建机器需要安装该证书及其私钥；可通过 `PILE_SIGN_IDENTITY` 指定其他证书的 SHA-1 指纹来覆盖默认值。产物未经过公证；首次打开时请右键点击图标选择「打开」。若要在设置里启用「登录时启动」，请先把 pile.app 放进「应用程序」文件夹。

Sparkle 框架及其辅助程序会一起嵌入，并使用同一张证书签名。首次设置在钥匙串的 `com.akira1ce.pile` 账户下创建独立 EdDSA 更新密钥，只有公钥写入 `Resources/Info.plist`。请安全备份私钥：后续更新必须使用原来的密钥。设置脚本会复用已有密钥，并拒绝与应用公钥不同的密钥。其他开发者可以使用仓库中的公钥编译；发布更新需要原私钥。

### 发布更新

按顺序操作的发布步骤见 [发布与应用内更新手册](docs/releasing.md)。

1. 递增 `Resources/Info.plist` 中的版本号与 build number，编写 `docs/releases/<版本>.md`。
2. 运行 `./Scripts/build-dmg.sh release`，得到 DMG 和暂存的已签名更新源 `build/updates/appcast.xml`，更新说明会嵌入其中。
3. 提交并推送本次代码。
4. 运行 `./Scripts/release.sh`。它会用版本号作为 tag 创建 GitHub Release、上传 `build/pile-<版本>.dmg`、等待附件可下载，再运行 `publish-updates.sh` 校验签名并同步 `site/appcast.xml`。
5. 脚本会自动提交并推送更新源到 `main`，现有 Pages 工作流会发布到 `https://akira1ce.github.io/pile/appcast.xml`。如果手动上传了 Release，则改为运行 `./Scripts/publish-updates.sh` 并自行提交更新源。

如果 tag 带 `v`，打包时指定：`PILE_RELEASE_TAG=v1.2.0 ./Scripts/build-dmg.sh release`。请先上传安装包，再同步更新源，避免用户提前收到无法下载的更新。已签名的更新源不要手动修改。首次设置会为初始空更新源签名，此时检查更新显示没有新版本。

含更新功能的首个版本仍需手动安装一次，后续可在 pile 内更新。默认自动检查新版本，下载和安装由用户确认；系统信息上报和静默安装均关闭。

### 更新后的辅助功能授权

构建脚本在不同版本间使用同一张证书，保持签名身份稳定。更新时请保持相同的签名证书、Bundle ID 和安装路径。从之前的 ad-hoc 构建切换到证书签名时，可能需要重新授权一次。

如果更新后提示没有权限，请退出 pile，在「系统设置 → 隐私与安全性 → 辅助功能」中删除旧的 pile 条目，重新添加 `/Applications/pile.app`，然后重新启动。请固定从「应用程序」文件夹运行，并在安装下一次构建时验证授权是否保留。

### 首次运行

1. 启动 pile，按引导在「系统设置 → 隐私与安全性 → 辅助功能」中勾选 pile
2. 授权后自动打开设置窗口
3. 关闭设置窗口后，居中、画布与切换快捷键即可使用

## 工作原理与权限

- **辅助功能** — 通过 `AXUIElement` 读取窗口位置、尺寸、最小化状态，并执行移动、缩放、关闭、最小化、聚焦与置顶；未授权时快捷键不可用，菜单会提供引导
- **窗口发现** — 常驻 `WindowStore` 统一合并 CGWindowList、按应用的 AX worker 与 SkyLight Space 归属；过滤器和功能都读取同一份仓库，当前 Space 的屏幕外窗口也仍然可见
- **全局快捷键** — 预设与 `·` 使用 Carbon `RegisterEventHotKey`；`⌥ + ⌘ + ← / →` 只在画布展开时注册；`⌥ + Tab` 需要按下 / 松开语义，改由会话级 `CGEvent` tap 处理，被系统禁用后会自动重新启用
- **切换器浮层** — 非激活的 `NSPanel`（`.nonactivatingPanel`、`popUpMenu` 层级、可加入所有空间），不会抢走当前应用的焦点，悬停与点击也不改变系统焦点
- **画布状态** — 按真实 Space ID 与显示器 UUID 保存画布；收起时读取当前激活窗口的实时 AX 尺寸，切回原桌面无需用窗口签名猜测
- **焦点监听** — 按应用的 `AXObserver` worker 把聚焦、应用激活、隐藏和退出写回同一仓库；激活窗口会在所在屏幕居中，展开中的画布则整体移动并保持当前窗口居中
- **窗口管理留在本机** — 窗口信息与偏好保存在本机；Sparkle 通过 HTTPS 检查更新源和下载安装包，不上报系统信息

## 架构

应用使用单个 SwiftPM 可执行 target，源码按职责分目录；功能专用的界面和配套代码放在一起。

```
Sources/
├─ App/
│  ├─ main.swift                       # NSApplication 启动入口
│  └─ AppController.swift              # 生命周期、菜单栏、权限、快捷键与窗口协调
├─ Layout/
│  ├─ CanvasManager.swift              # 按 Space 保存的横向画布状态与切换
│  └─ WindowGeometry.swift             # 屏幕几何、预设与画布槽位计算
├─ WindowSystem/
│  ├─ Window.swift                     # 稳定 ID 的窗口模型与操作
│  ├─ WindowFilter.swift               # 可见、当前 Space 过滤与排序
│  ├─ WindowState.swift                # 可见性、Space、焦点与事件顺序
│  ├─ WindowStore/
│  │  ├─ WindowStore.swift             # 单一窗口仓库与订阅
│  │  ├─ AXAppWorker.swift             # 按应用的 AX 队列与观察者
│  │  ├─ AXEventThread.swift           # 专用 AX 通知 run loop
│  │  ├─ WindowServerSnapshot.swift    # CGWindowList 与离屏发现
│  │  └─ WindowStoreInbox.swift        # worker 到主线程的有序事件投递
│  ├─ RunningApplicationsMonitor.swift # 启动、退出与激活策略监听
│  ├─ HSSkyLight.swift                 # 运行时加载的 Space 查询
│  ├─ WindowScreens.swift              # 当前 Space 与屏幕坐标辅助
│  ├─ WindowAnimator.swift             # 共享的 AX 帧动画
│  └─ WindowSystem.swift               # 启动与辅助功能信任检查
├─ Input/
│  ├─ HotKeyManager.swift              # Carbon 全局快捷键（预设、画布展开）
│  └─ OptionTabMonitor.swift           # CGEvent tap（键盘与外部左键点击取消）
└─ Features/
   ├─ FocusSwitcher/
   │  ├─ FocusSwitcher.swift           # 切换器控制器、数据模型、非激活面板
   │  └─ FocusSwitcherView.swift       # Liquid Glass 横向窗口条与悬停操作
   ├─ Settings/
   │  ├─ SettingsView.swift            # 设置窗口（通用 / 预设 / 展开 / 关于）
   │  ├─ PreferencesStore.swift        # 偏好持久化与校验（UserDefaults + Codable）
   │  └─ LaunchAtLogin.swift           # SMAppService 登录项
   ├─ Onboarding/
   │  └─ PermissionOnboardingView.swift # 辅助功能权限引导
   └─ Updates/
      └─ UpdateController.swift       # Sparkle 生命周期、菜单操作与更新设置
```

窗口状态和过滤回归测试位于 `Tests/pileTests/WindowStateTests.swift`。

## 已知边界

- 最小化、全屏与非标准窗口（对话框、浮动面板等）不会出现在画布与切换器中
- 画布只支持横向展开；被移到屏幕外的窗口可能受应用自身位置限制，或被系统放到相邻显示器
- 切换器与画布处理当前桌面跨显示器的窗口；开启独立 Space 时取各屏当前 Space 的并集
- 切换器不提供窗口实时预览、按应用分组或跨全屏空间切换
- 个别应用的窗口可能拒绝 AX 调整或关闭 / 最小化操作，pile 会保持原状
