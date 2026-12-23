import OSLog

enum WindowDiagnostics {
    static let logger = Logger(subsystem: "com.akira1ce.pile", category: "WindowDiagnostics")
}

nonisolated func windowDiagnostic(_ message: String) {
    WindowDiagnostics.logger.notice("\(message, privacy: .public)")
}
