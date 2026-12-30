import Combine
import Foundation

enum HotKeyModifier: String, CaseIterable, Codable, Identifiable, Sendable {
    case option
    case control
    case shift

    var id: String { rawValue }

    var title: String {
        switch self {
        case .option: "Option (⌥)"
        case .control: "Control (⌃)"
        case .shift: "Shift (⇧)"
        }
    }

    var symbol: String {
        switch self {
        case .option: "⌥"
        case .control: "⌃"
        case .shift: "⇧"
        }
    }
}

struct WindowPresetSettings: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var widthPercent: Double
    var heightPercent: Double

    init(id: UUID = UUID(), widthPercent: Double, heightPercent: Double) {
        self.id = id
        self.widthPercent = widthPercent
        self.heightPercent = heightPercent
    }
}

/// Shared expansion gap; retains its stored name for compatibility with existing preferences.
struct StackedModeSettings: Codable, Equatable, Sendable {
    var gap: Double

    static let defaults = StackedModeSettings(gap: 10)

    var isValid: Bool {
        gap.isFinite && (2...20).contains(gap) && gap.truncatingRemainder(dividingBy: 2) == 0
    }

    static func clampedGap(_ value: Double) -> Double {
        guard value.isFinite else { return defaults.gap }
        let clamped = min(20, max(2, value))
        return (clamped / 2).rounded() * 2
    }
}

struct AppPreferences: Codable, Equatable, Sendable {
    var modifier: HotKeyModifier
    var expandMode: LayoutMode
    var stacked: StackedModeSettings
    var animationsEnabled: Bool
    var autoAddNewWindows: Bool
    var presets: [WindowPresetSettings]

    private enum CodingKeys: String, CodingKey {
        case modifier
        case expandMode
        case stacked
        case animationsEnabled
        case autoAddNewWindows
        case presets
    }

    /// The gap used to be a global field; these keys only exist to migrate it.
    private enum LegacyCodingKeys: String, CodingKey {
        case stackGap
    }

    init(
        modifier: HotKeyModifier,
        expandMode: LayoutMode = .stacked,
        stacked: StackedModeSettings = .defaults,
        animationsEnabled: Bool = true,
        autoAddNewWindows: Bool = true,
        presets: [WindowPresetSettings]
    ) {
        self.modifier = modifier
        self.expandMode = expandMode
        self.stacked = stacked
        self.animationsEnabled = animationsEnabled
        self.autoAddNewWindows = autoAddNewWindows
        self.presets = presets
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // A stored modifier we no longer support (e.g. "command") must not take the
        // rest of the preferences down with it, so fall back per-field.
        modifier = (try? container.decode(HotKeyModifier.self, forKey: .modifier)) ?? .option
        let storedExpandMode = (try? container.decode(LayoutMode.self, forKey: .expandMode)) ?? .stacked
        expandMode = LayoutMode.expandModes.contains(storedExpandMode) ? storedExpandMode : .stacked
        if let stored = try? container.decode(StackedModeSettings.self, forKey: .stacked) {
            stacked = stored
        } else {
            let legacy = try? decoder.container(keyedBy: LegacyCodingKeys.self)
            let legacyGap = legacy.flatMap { try? $0.decode(Double.self, forKey: .stackGap) }
            // Normalize on the way in: an out-of-range legacy gap would otherwise
            // fail validation and discard the presets along with it.
            stacked = StackedModeSettings(
                gap: StackedModeSettings.clampedGap(legacyGap ?? StackedModeSettings.defaults.gap)
            )
        }
        animationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .animationsEnabled) ?? true
        autoAddNewWindows = try container.decodeIfPresent(Bool.self, forKey: .autoAddNewWindows) ?? true
        presets = try container.decode([WindowPresetSettings].self, forKey: .presets)
    }

    static let defaults = AppPreferences(
        modifier: .option,
        presets: [
            WindowPresetSettings(widthPercent: 60, heightPercent: 72),
            WindowPresetSettings(widthPercent: 72, heightPercent: 78),
            WindowPresetSettings(widthPercent: 98, heightPercent: 98),
        ]
    )
}

@MainActor
final class PreferencesStore: ObservableObject {
    private static let storageKey = "pile.preferences.v1"
    private let userDefaults: UserDefaults

    @Published private(set) var preferences: AppPreferences
    var onChange: ((AppPreferences, AppPreferences) -> Void)?

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        if let data = userDefaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(AppPreferences.self, from: data),
           Self.isValid(decoded) {
            preferences = decoded
        } else {
            preferences = .defaults
        }
    }

    var layoutPresets: [LayoutPreset] {
        preferences.presets.enumerated().map { index, preset in
            LayoutPreset(
                number: index + 1,
                widthPercent: preset.widthPercent,
                heightPercent: preset.heightPercent
            )
        }
    }

    func layoutPreset(number: Int) -> LayoutPreset? {
        guard preferences.presets.indices.contains(number - 1) else { return nil }
        let settings = preferences.presets[number - 1]
        return LayoutPreset(
            number: number,
            widthPercent: settings.widthPercent,
            heightPercent: settings.heightPercent
        )
    }

    func setModifier(_ modifier: HotKeyModifier) {
        guard modifier != preferences.modifier else { return }
        var updated = preferences
        updated.modifier = modifier
        save(updated)
    }

    func setExpandMode(_ mode: LayoutMode) {
        guard mode != preferences.expandMode, LayoutMode.expandModes.contains(mode) else { return }
        var updated = preferences
        updated.expandMode = mode
        save(updated)
    }

    func setStackedGap(_ value: Double) {
        var updated = preferences
        updated.stacked.gap = StackedModeSettings.clampedGap(value)
        save(updated)
    }

    func setAnimationsEnabled(_ enabled: Bool) {
        var updated = preferences
        updated.animationsEnabled = enabled
        save(updated)
    }

    func setAutoAddNewWindows(_ enabled: Bool) {
        var updated = preferences
        updated.autoAddNewWindows = enabled
        save(updated)
    }

    func widthPercent(for id: UUID) -> Double? {
        preferences.presets.first(where: { $0.id == id })?.widthPercent
    }

    func heightPercent(for id: UUID) -> Double? {
        preferences.presets.first(where: { $0.id == id })?.heightPercent
    }

    func setWidth(_ value: Double, for id: UUID) {
        updatePreset(id: id) { $0.widthPercent = Self.clamped(value) }
    }

    func setHeight(_ value: Double, for id: UUID) {
        updatePreset(id: id) { $0.heightPercent = Self.clamped(value) }
    }

    func addPreset() {
        guard preferences.presets.count < 5 else { return }
        var updated = preferences
        updated.presets.append(WindowPresetSettings(widthPercent: 80, heightPercent: 85))
        save(updated)
    }

    func removePreset(id: UUID) {
        guard preferences.presets.count > 1,
              preferences.presets.contains(where: { $0.id == id }) else { return }
        var updated = preferences
        updated.presets.removeAll { $0.id == id }
        save(updated)
    }

    private func updatePreset(id: UUID, update: (inout WindowPresetSettings) -> Void) {
        guard let index = preferences.presets.firstIndex(where: { $0.id == id }) else { return }
        var updated = preferences
        update(&updated.presets[index])
        save(updated)
    }

    private func save(_ updated: AppPreferences) {
        guard Self.isValid(updated), updated != preferences else { return }
        let old = preferences
        preferences = updated
        if let data = try? JSONEncoder().encode(updated) {
            userDefaults.set(data, forKey: Self.storageKey)
        }
        onChange?(old, updated)
    }

    private static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(100, max(1, value.rounded()))
    }

    private static func isValid(_ preferences: AppPreferences) -> Bool {
        (1...5).contains(preferences.presets.count)
            && LayoutMode.expandModes.contains(preferences.expandMode)
            && preferences.stacked.isValid
            && preferences.presets.allSatisfy {
                $0.widthPercent.isFinite && (1...100).contains($0.widthPercent)
                    && $0.heightPercent.isFinite && (1...100).contains($0.heightPercent)
            }
    }
}
