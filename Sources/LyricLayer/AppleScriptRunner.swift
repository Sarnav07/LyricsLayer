import Foundation

enum AppleScriptRunError: Error {
    case applicationUnavailable
    case permissionDenied
    case timeout
    case failed(String)
}

enum AppleScriptRunner {
    static func read(_ source: String, applicationURL: URL, timeout: TimeInterval) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result { try run(source, applicationURL: applicationURL, timeout: timeout) })
            }
        }
    }

    static func run(_ source: String, applicationURL: URL, timeout: TimeInterval) throws -> String {
        let path = applicationURL.path
        guard FileManager.default.fileExists(atPath: path) else { throw AppleScriptRunError.applicationUnavailable }
        let escapedPath = path.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
        let process = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        let finished = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source.replacingOccurrences(of: "__APPLICATION_PATH__", with: escapedPath)]
        process.standardOutput = stdout
        process.standardError = stderr
        process.terminationHandler = { _ in finished.signal() }
        try process.run()

        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            process.waitUntilExit()
            throw AppleScriptRunError.timeout
        }

        let error = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        if process.terminationStatus != 0 {
            if error.contains("(-1743)") { throw AppleScriptRunError.permissionDenied }
            if error.contains("(-600)") || error.contains("(-609)") { throw AppleScriptRunError.applicationUnavailable }
            if error.contains("(-1712)") { throw AppleScriptRunError.timeout }
            throw AppleScriptRunError.failed(error.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }
}
