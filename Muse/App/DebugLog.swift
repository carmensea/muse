import Foundation

/// Startup diagnostics, visible in Xcode's console and `devicectl ... launch --console`.
/// Prefixed with seconds since the process started.
nonisolated func debugLog(_ message: @autoclosure () -> String) {
    #if DEBUG
    let elapsed = ProcessInfo.processInfo.systemUptime - launchUptime
    print(String(format: "[Muse %7.2fs] ", elapsed) + message())
    #endif
}

private let launchUptime = ProcessInfo.processInfo.systemUptime
