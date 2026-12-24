import ApplicationServices

@MainActor
enum WindowSystem {
    static func isTrusted(prompt: Bool = false) -> Bool {
        let options: CFDictionary? = prompt
            ? ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            : nil
        return AXIsProcessTrustedWithOptions(options)
    }

    static func start() {
        AXSelfRequestGuard.install()
        WindowStore.shared.startIfNeeded()
    }
}
