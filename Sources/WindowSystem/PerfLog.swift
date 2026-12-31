import Foundation
import OSLog

/// Opt-in animation/layout diagnostics. Disabled by default; enable with
/// `defaults write com.akira1ce.pile pilePerfLogging -bool YES` (or `PILE_PERF_LOG=1`),
/// restart pile, and read the `com.akira1ce.pile` / `Perf` category in the unified log.
/// Set `PILE_PERF_LOG_FILE=/path/to/file` to also append the same lines to a file.
@MainActor
final class PerfLog {
    static let isEnabled: Bool = {
        if ProcessInfo.processInfo.environment["PILE_PERF_LOG"] == "1" {
            return true
        }
        return UserDefaults.standard.bool(forKey: "pilePerfLogging")
    }()

    static let shared = PerfLog()

    private static let slowTickFactor = 1.2
    private static let slowWriteMS = 4.0
    private static let slowReadMS = 4.0
    private static let slowLayoutMS = 10.0
    private static let slowMenuMS = 4.0

    private let logger = Logger(subsystem: "com.akira1ce.pile", category: "Perf")
    private var fileHandle: FileHandle?

    private var windowStart = ProcessInfo.processInfo.systemUptime
    private var lastLayoutAt: TimeInterval?

    private var ticks = 0
    private var missed = 0
    private var animMax = 0
    private var writeCount = 0
    private var readCount = 0
    private var suppressCount = 0
    private var retargetCount = 0
    private var settleCount = 0
    private var menuCount = 0
    private var gaps: [Double] = []
    private var workTimes: [Double] = []
    private var writeTimes: [Double] = []
    private var readTimes: [Double] = []
    private var settleTimes: [Double] = []
    private var menuTimes: [Double] = []

    private init() {
        if let path = ProcessInfo.processInfo.environment["PILE_PERF_LOG_FILE"], !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            FileManager.default.createFile(atPath: path, contents: nil)
            fileHandle = try? FileHandle(forWritingTo: url)
        }
    }

    // MARK: - Recording

    func recordTickGap(_ gap: TimeInterval, budget: TimeInterval) {
        guard Self.isEnabled else { return }
        let ms = gap * 1000
        ticks += 1
        gaps.append(ms)
        if ms > budget * 1000 * 1.5 {
            missed += 1
        }
    }

    func recordTick(work: TimeInterval, animations: Int, budget: TimeInterval) {
        guard Self.isEnabled else { return }
        let ms = work * 1000
        workTimes.append(ms)
        animMax = max(animMax, animations)
        if ms > budget * 1000 * Self.slowTickFactor {
            emit("perf.slow kind=tick ms=\(fmt(ms)) budget_ms=\(fmt(budget * 1000)) anim=\(animations)")
        }
        flushIfDue()
    }

    func recordAXWrite(duration: TimeInterval, windowID: Int, op: String) {
        guard Self.isEnabled else { return }
        let ms = duration * 1000
        writeCount += 1
        writeTimes.append(ms)
        if ms > Self.slowWriteMS {
            emit("perf.slow kind=ax window=\(windowID) op=\(op) ms=\(fmt(ms))")
        }
    }

    func recordAXRead(duration: TimeInterval, windowID: Int, op: String) {
        guard Self.isEnabled else { return }
        let ms = duration * 1000
        readCount += 1
        readTimes.append(ms)
        if ms > Self.slowReadMS {
            emit("perf.slow kind=read window=\(windowID) op=\(op) ms=\(fmt(ms))")
        }
    }

    func recordSuppress(duration: TimeInterval) {
        guard Self.isEnabled else { return }
        suppressCount += 1
        let ms = duration * 1000
        if ms > Self.slowWriteMS {
            emit("perf.slow kind=suppress ms=\(fmt(ms))")
        }
    }

    func recordRetarget() {
        guard Self.isEnabled else { return }
        retargetCount += 1
    }

    func recordSettle(windowID: Int, duration: TimeInterval, retargets: Int) {
        guard Self.isEnabled else { return }
        let ms = duration * 1000
        settleCount += 1
        settleTimes.append(ms)
        emit("perf.anim window=\(windowID) event=settle total_ms=\(fmt(ms)) retargets=\(retargets)")
    }

    func recordMenuRebuild(duration: TimeInterval) {
        guard Self.isEnabled else { return }
        let ms = duration * 1000
        menuCount += 1
        menuTimes.append(ms)
        if ms > Self.slowMenuMS {
            emit("perf.slow kind=menu ms=\(fmt(ms))")
        }
    }

    func recordLayout(
        action: String,
        columns: Int,
        windows: Int,
        moved: Int,
        skipped: Int,
        duration: TimeInterval
    ) {
        guard Self.isEnabled else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let ms = duration * 1000
        var line = "perf.layout action=\(action) columns=\(columns) windows=\(windows) moved=\(moved) skipped=\(skipped) total_ms=\(fmt(ms))"
        if let lastLayoutAt {
            line += " since_prev_ms=\(fmt((now - lastLayoutAt) * 1000))"
        }
        lastLayoutAt = now
        emit(line)
        if ms > Self.slowLayoutMS {
            emit("perf.slow kind=layout action=\(action) ms=\(fmt(ms)) windows=\(windows) moved=\(moved)")
        }
        flushIfDue()
    }

    func flushIfDue(force: Bool = false) {
        guard Self.isEnabled else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - windowStart
        if !force, elapsed < 1.0 { return }
        let hasData = ticks > 0 || writeCount > 0 || readCount > 0 || suppressCount > 0
            || retargetCount > 0 || settleCount > 0 || menuCount > 0
        guard hasData else {
            windowStart = now
            return
        }

        let gapP50 = pct(gaps, 0.50)
        let hz = gapP50 > 0 ? 1000 / gapP50 : 0
        emit(
            "perf.tick hz=\(fmt(hz)) ticks=\(ticks)"
            + " gap_p50=\(fmt(gapP50)) gap_p95=\(fmt(pct(gaps, 0.95))) gap_max=\(fmt(gaps.max() ?? 0)) missed=\(missed)"
            + " anim_max=\(animMax) writes=\(writeCount)"
            + " write_p50=\(fmt(pct(writeTimes, 0.50))) write_p95=\(fmt(pct(writeTimes, 0.95))) write_max=\(fmt(writeTimes.max() ?? 0))"
            + " work_p50=\(fmt(pct(workTimes, 0.50))) work_p95=\(fmt(pct(workTimes, 0.95))) work_max=\(fmt(workTimes.max() ?? 0))"
            + " reads=\(readCount) read_max=\(fmt(readTimes.max() ?? 0)) suppress=\(suppressCount)"
            + " retargets=\(retargetCount) settles=\(settleCount) settle_max=\(fmt(settleTimes.max() ?? 0))"
            + " menus=\(menuCount) menu_p95=\(fmt(pct(menuTimes, 0.95)))"
        )

        ticks = 0
        missed = 0
        animMax = 0
        writeCount = 0
        readCount = 0
        suppressCount = 0
        retargetCount = 0
        settleCount = 0
        menuCount = 0
        gaps.removeAll(keepingCapacity: true)
        workTimes.removeAll(keepingCapacity: true)
        writeTimes.removeAll(keepingCapacity: true)
        readTimes.removeAll(keepingCapacity: true)
        settleTimes.removeAll(keepingCapacity: true)
        menuTimes.removeAll(keepingCapacity: true)
        windowStart = now
    }

    // MARK: - Output

    private func emit(_ line: String) {
        logger.notice("\(line, privacy: .public)")
        if let fileHandle {
            try? fileHandle.write(contentsOf: Data((line + "\n").utf8))
        }
    }

    private func pct(_ values: [Double], _ fraction: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let index = min(sorted.count - 1, Int(Double(sorted.count - 1) * fraction))
        return sorted[index]
    }

    private func fmt(_ value: Double) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}
