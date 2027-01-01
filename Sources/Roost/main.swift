import AppKit

MainActor.assumeIsolated {
    if FileDialogs.isProbe { FileDialogs.runProbe() }
    let delegate = AppDelegate()
    NSApplication.shared.delegate = delegate
    NSApplication.shared.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { NSApplication.shared.run() }
}
