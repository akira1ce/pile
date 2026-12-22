import AppKit
import SwiftUI

private enum SettingsCategory: String, CaseIterable, Identifiable {
    case general
    case presets
    case expand
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "通用"
        case .presets: "预设"
        case .expand: "展开"
        case .about: "关于"
        }
    }

    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .presets: "square.grid.2x2"
        case .expand: "square.on.square"
        case .about: "info.circle"
        }
    }

    var preferredContentSize: CGSize {
        switch self {
        case .general: CGSize(width: 420, height: 500)
        case .presets: CGSize(width: 420, height: 600)
        case .expand: CGSize(width: 420, height: 600)
        case .about: CGSize(width: 420, height: 400)
        }
    }
}

@MainActor
struct SettingsView: View {
    @ObservedObject var store: PreferencesStore
    @ObservedObject var updates: UpdateController
    let onPreferredContentSizeChange: @MainActor (CGSize) -> Void
    let onCaptureWindowSize: @MainActor (@escaping @MainActor (Double, Double) -> Void) -> Void

    @State private var selection: SettingsCategory = .general
    @State private var selectedPresetID: UUID?
    @State private var launchAtLoginEnabled = LaunchAtLogin.isEnabled
    @State private var launchAtLoginRequiresApproval = LaunchAtLogin.requiresApproval
    @State private var launchAtLoginError: String?
    @State private var captureMessage: String?

    init(
        store: PreferencesStore,
        updates: UpdateController,
        onPreferredContentSizeChange: @escaping @MainActor (CGSize) -> Void = { _ in },
        onCaptureWindowSize: @escaping @MainActor (@escaping @MainActor (Double, Double) -> Void) -> Void = { _ in }
    ) {
        self.store = store
        self.updates = updates
        self.onPreferredContentSizeChange = onPreferredContentSizeChange
        self.onCaptureWindowSize = onCaptureWindowSize
    }

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            tabBar
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
            detail
                .id(selection)
                .transition(.opacity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .font(.system(size: 13))
        .ignoresSafeArea(.container, edges: .top)
        .onAppear {
            refreshLaunchAtLoginState()
            onPreferredContentSizeChange(selection.preferredContentSize)
        }
        .onChange(of: selection) { _, category in
            onPreferredContentSizeChange(category.preferredContentSize)
        }
        .onChange(of: store.preferences.presets) { _, presets in
            if selectedPresetID == nil || !presets.contains(where: { $0.id == selectedPresetID }) {
                selectedPresetID = presets.first?.id
            }
        }
    }

    private var titleBar: some View {
        HStack {
            Spacer()
            Text("pile")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.85))
            Spacer()
        }
        .frame(height: 30)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private var tabBar: some View {
        HStack(spacing: 6) {
            ForEach(SettingsCategory.allCases) { category in
                tabButton(category)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private func tabButton(_ category: SettingsCategory) -> some View {
        let isSelected = selection == category
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                selection = category
            }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: category.symbol)
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Text(category.title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            }
            .frame(width: 78, height: 50)
            .background(
                isSelected ? Color.primary.opacity(0.09) : Color.clear,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(category.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var detail: some View {
        switch selection {
        case .general: generalPage
        case .presets: presetsPage
        case .expand: expandPage
        case .about: aboutPage
        }
    }

    private func page<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                content()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - 通用

    private var generalPage: some View {
        page {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("快捷键修饰键")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    modifierPicker
                }
                .padding(14)

                groupDivider

                preferenceRow(
                    title: "窗口动画",
                    subtitle: "居中和展开时平滑移动与缩放",
                    symbol: "sparkles"
                ) {
                    Toggle("窗口动画", isOn: Binding(
                        get: { store.preferences.animationsEnabled },
                        set: { store.setAnimationsEnabled($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                groupDivider

                preferenceRow(
                    title: "登录时启动",
                    subtitle: launchAtLoginDescription,
                    symbol: "power"
                ) {
                    Toggle("登录时启动", isOn: Binding(
                        get: { launchAtLoginEnabled },
                        set: { setLaunchAtLogin($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
            }
            .settingsGroup()

            VStack(spacing: 0) {
                shortcutRow(title: "居中窗口", keys: "\(store.preferences.modifier.symbol) + 1–\(store.preferences.presets.count)")
                groupDivider
                shortcutRow(title: "\(store.preferences.expandMode.title) / 收起", keys: "\(store.preferences.modifier.symbol) + ·")
                groupDivider
                shortcutRow(title: "切换窗口", keys: "\(store.preferences.modifier.symbol) + Tab")
            }
            .settingsGroup()
        }
    }

    private func preferenceRow<Control: View>(
        title: String,
        subtitle: String,
        symbol: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        let subtitleColor: Color = title == "登录时启动" && launchAtLoginError != nil ? .red : .secondary
        return HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(subtitleColor)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            control()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var modifierPicker: some View {
        HStack(spacing: 2) {
            ForEach(HotKeyModifier.allCases) { modifier in
                let isSelected = store.preferences.modifier == modifier
                Button {
                    store.setModifier(modifier)
                } label: {
                    Text(modifierLabel(modifier))
                        .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background(
                            isSelected ? Color(nsColor: .windowBackgroundColor) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .shadow(color: isSelected ? Color.black.opacity(0.12) : .clear, radius: 1, y: 1)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(modifier.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func modifierLabel(_ modifier: HotKeyModifier) -> String {
        switch modifier {
        case .option: "⌥ Option"
        case .control: "⌃ Control"
        case .shift: "⇧ Shift"
        }
    }

    private func shortcutRow(title: String, keys: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13, weight: .medium))
            Spacer()
            keyCaps(keys)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func keyCaps(_ keys: String) -> some View {
        let parts = keys.components(separatedBy: " + ")
        return HStack(spacing: 4) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index > 0 {
                    Text("+")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Text(part)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        }
    }

    // MARK: - 预设

    private var selectedPreset: WindowPresetSettings? {
        store.preferences.presets.first { $0.id == selectedPresetID } ?? store.preferences.presets.first
    }

    private var presetsPage: some View {
        page {
            VStack(spacing: 6) {
                ForEach(Array(store.preferences.presets.enumerated()), id: \.element.id) { index, preset in
                    presetRow(index: index, preset: preset)
                }
            }

            Button {
                store.addPreset()
                selectedPresetID = store.preferences.presets.last?.id
            } label: {
                Label("添加预设", systemImage: "plus")
                    .font(.system(size: 12))
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
            }
            .buttonStyle(.plain)
            .foregroundStyle(store.preferences.presets.count >= 5 ? Color.secondary.opacity(0.5) : Color.secondary)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [4]))
            )
            .disabled(store.preferences.presets.count >= 5)
            .padding(.top, 2)

            if let preset = selectedPreset {
                presetStage(preset)
            }

            Button {
                captureMessage = nil
                onCaptureWindowSize { width, height in
                    guard let preset = selectedPreset else { return }
                    store.setWidth(width, for: preset.id)
                    store.setHeight(height, for: preset.id)
                    captureMessage = "已读取当前窗口：\(Int(width))% × \(Int(height))%"
                }
            } label: {
                Label("读取当前窗口大小", systemImage: "rectangle.dashed")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)

            if let captureMessage {
                Text(captureMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.accentColor)
                    .frame(maxWidth: .infinity)
            }

            Text("拖动预览框四角调整，自动吸附 5%")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }

    private func presetRow(index: Int, preset: WindowPresetSettings) -> some View {
        let isSelected = preset.id == selectedPreset?.id
        return HStack(spacing: 10) {
            Text("\(index + 1)")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(isSelected ? .white : .primary)
                .frame(width: 22, height: 22)
                .background(isSelected ? Color.accentColor : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))

            presetThumb(width: preset.widthPercent, height: preset.heightPercent, size: CGSize(width: 40, height: 26))

            Text("\(Int(preset.widthPercent))% × \(Int(preset.heightPercent))%")
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                store.removePreset(id: preset.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .opacity(isSelected ? 1 : 0.45)
            .disabled(store.preferences.presets.count <= 1)
            .accessibilityLabel("删除预设 \(index + 1)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            isSelected ? Color(nsColor: .windowBackgroundColor) : Color.primary.opacity(0.035),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture { selectedPresetID = preset.id }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func presetThumb(width: Double, height: Double, size: CGSize) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.primary.opacity(0.05))
                .overlay {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                }
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color.accentColor.opacity(0.18))
                .overlay {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.75), lineWidth: 1)
                }
                .frame(
                    width: max(8, size.width * width / 100),
                    height: max(6, size.height * height / 100)
                )
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }

    private func presetStage(_ preset: WindowPresetSettings) -> some View {
        GeometryReader { geometry in
            let stageSize = geometry.size
            let frameWidth = max(0.12, preset.widthPercent / 100) * (stageSize.width - 16)
            let frameHeight = max(0.12, preset.heightPercent / 100) * (stageSize.height - 16)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), style: StrokeStyle(lineWidth: 1, dash: [4]))
                            .padding(8)
                    }

                let originX = (stageSize.width - frameWidth) / 2
                let originY = (stageSize.height - frameHeight) / 2
                ZStack {
                    Text("\(Int(preset.widthPercent)) × \(Int(preset.heightPercent))")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.accentColor)
                }
                .frame(width: frameWidth, height: frameHeight)
                .background(
                    Color.accentColor.opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                }
                .overlay(alignment: .topLeading) { resizeHandle(corner: .topLeading) }
                .overlay(alignment: .topTrailing) { resizeHandle(corner: .topTrailing) }
                .overlay(alignment: .bottomLeading) { resizeHandle(corner: .bottomLeading) }
                .overlay(alignment: .bottomTrailing) { resizeHandle(corner: .bottomTrailing) }
                .offset(x: originX, y: originY)
            }
        }
        .frame(height: 172)
        .accessibilityHidden(true)
    }

    private enum ResizeCorner {
        case topLeading, topTrailing, bottomLeading, bottomTrailing
    }

    private func resizeHandle(corner: ResizeCorner) -> some View {
        Circle()
            .fill(Color(nsColor: .windowBackgroundColor))
            .frame(width: 14, height: 14)
            .overlay {
                Circle()
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
            }
            .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
            .offset(
                x: corner == .topLeading || corner == .bottomLeading ? -7 : 7,
                y: corner == .topLeading || corner == .topTrailing ? -7 : 7
            )
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard let preset = selectedPreset else { return }
                        let dx = corner == .topLeading || corner == .bottomLeading ? -1.0 : 1.0
                        let dy = corner == .topLeading || corner == .topTrailing ? -1.0 : 1.0
                        let width = store.widthPercent(for: preset.id) ?? preset.widthPercent
                        let height = store.heightPercent(for: preset.id) ?? preset.heightPercent
                        let snap: (Double) -> Double = { value in
                            min(100, max(10, (value / 5).rounded() * 5))
                        }
                        store.setWidth(snap(width + value.translation.width / 4 * dx), for: preset.id)
                        store.setHeight(snap(height + value.translation.height / 2.6 * dy), for: preset.id)
                    }
            )
    }

    // MARK: - 展开

    private var expandPage: some View {
        page {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("排列方式")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(store.preferences.expandMode.title)
                            .font(.system(size: 12, weight: .medium))
                    }
                    Picker("排列方式", selection: Binding(
                        get: { store.preferences.expandMode },
                        set: { store.setExpandMode($0) }
                    )) {
                        ForEach(LayoutMode.expandModes) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                }
                .padding(14)

                groupDivider

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("窗口间距")
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        Text("\(Int(store.preferences.stacked.gap)) pt")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { store.preferences.stacked.gap },
                            set: { store.setStackedGap($0) }
                        ),
                        in: 2...20,
                        step: 2
                    )
                    HStack {
                        Text("2 pt")
                        Spacer()
                        Text("20 pt")
                    }
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                }
                .padding(14)
            }
            .settingsGroup()

            expandStage

            VStack(alignment: .leading, spacing: 2) {
                Text(store.preferences.expandMode.title + "排列")
                    .font(.system(size: 13, weight: .semibold))
                Text(expandModeDescription)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 2)
        }
    }

    private var expandModeDescription: String {
        switch store.preferences.expandMode {
        case .vertical: "窗口上下错开，露出标题栏"
        case .horizontal: "窗口左右错开，露出标题栏"
        default: "窗口依次错开，露出标题栏，方便切换"
        }
    }

    private var expandStage: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let windowWidth = size.width * 0.46
            let windowHeight = size.height * 0.58
            let gap = store.preferences.stacked.gap
            let step = 6 + gap * 1.6
            let shiftX = store.preferences.expandMode == .vertical ? 0.0 : step
            let shiftY = store.preferences.expandMode == .horizontal ? 0.0 : step
            let originX = (size.width - (windowWidth + shiftX * 2)) / 2
            let originY = (size.height - (windowHeight + shiftY * 2)) / 2

            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), style: StrokeStyle(lineWidth: 1, dash: [4]))
                            .padding(8)
                    }

                ForEach(Array((0..<3).reversed()), id: \.self) { index in
                    windowShape(width: windowWidth, height: windowHeight)
                        .offset(x: originX + shiftX * Double(index), y: originY + shiftY * Double(index))
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .frame(height: 196)
        .accessibilityHidden(true)
    }

    private func windowShape(width: Double, height: Double) -> some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(Color(nsColor: .windowBackgroundColor))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            }
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .frame(height: 9)
            }
            .frame(width: width, height: height)
            .shadow(color: .black.opacity(0.08), radius: 3, y: 2)
    }

    // MARK: - 关于

    private var aboutPage: some View {
        page {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    appIcon
                    VStack(alignment: .leading, spacing: 3) {
                        Text("pile")
                            .font(.system(size: 19, weight: .bold))
                        Text("把当前屏幕的窗口摆整齐。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(appVersion)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .settingsGroup()

            VStack(spacing: 0) {
                preferenceRow(
                    title: "自动检查更新",
                    subtitle: "发现新版时提醒你，安装由你确认",
                    symbol: "arrow.down.circle"
                ) {
                    Toggle("自动检查更新", isOn: Binding(
                        get: { updates.automaticallyChecksForUpdates },
                        set: { updates.setAutomaticallyChecksForUpdates($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }

                groupDivider

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("检查更新")
                            .font(.system(size: 13, weight: .medium))
                        Text("查看是否有新的 pile 版本")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("检查更新…") {
                        updates.checkForUpdates()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!updates.canCheckForUpdates)
                }
                .padding(14)
            }
            .settingsGroup()
        }
    }

    @ViewBuilder private var appIcon: some View {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: 52, height: 52)
        } else {
            Image(systemName: "rectangle.3.group")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
                .frame(width: 52, height: 52)
        }
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    private var launchAtLoginDescription: String {
        if let launchAtLoginError { return launchAtLoginError }
        if launchAtLoginRequiresApproval {
            return "需要在「系统设置 → 通用 → 登录项」中允许"
        }
        return "登录 macOS 后自动在菜单栏运行"
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.set(enabled)
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = "操作失败，请确认 pile 已放在「应用程序」文件夹"
        }
        refreshLaunchAtLoginState()
    }

    private func refreshLaunchAtLoginState() {
        launchAtLoginEnabled = LaunchAtLogin.isEnabled
        launchAtLoginRequiresApproval = LaunchAtLogin.requiresApproval
    }

    private var groupDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 1)
    }
}

private extension View {
    func settingsGroup() -> some View {
        background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            }
    }
}
