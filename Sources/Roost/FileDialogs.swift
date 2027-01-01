import AppKit

/// Showing a file dialog blocks the whole app for as long as macOS's dialog service is stuck,
/// for example on a network drive that stopped answering. A second process tries it first.
enum FileDialogs {
    private static let probeArgument = "--probe-file-dialog"

    static var isProbe: Bool { CommandLine.arguments.contains(probeArgument) }

    @MainActor
    static func runProbe() -> Never {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let panel = NSOpenPanel()
        panel.alphaValue = 0
        panel.begin { _ in }
        exit(0)
    }

    static func areResponding(within limit: Duration = .seconds(6)) async -> Bool {
        let probe = Process()
        probe.executableURL = Bundle.main.executableURL
        probe.arguments = [probeArgument]
        probe.standardOutput = FileHandle.nullDevice
        probe.standardError = FileHandle.nullDevice
        guard (try? probe.run()) != nil else { return true }
        let deadline = ContinuousClock.now + limit
        while probe.isRunning, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        guard !probe.isRunning else {
            kill(probe.processIdentifier, SIGKILL)
            return false
        }
        return true
    }
}
