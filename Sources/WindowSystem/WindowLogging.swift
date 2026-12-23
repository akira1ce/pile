import OSLog

private let pileWindowLogger = Logger(subsystem: "com.akira1ce.pile", category: "WindowCore")

nonisolated func AKDebug(_ message: String) {
    pileWindowLogger.debug("\(message)")
}

nonisolated func AKError(_ message: String) {
    pileWindowLogger.error("\(message)")
}

nonisolated func AKGarbage(_ message: @autoclosure () -> String) {
    let message = message()
    pileWindowLogger.debug("\(message)")
}
