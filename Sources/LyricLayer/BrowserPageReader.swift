import Foundation
import LyricLayerCore

enum SupportedBrowser: String, CaseIterable, Identifiable, Sendable {
    case chrome = "com.google.Chrome"
    case safari = "com.apple.Safari"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .chrome: "Chrome"
        case .safari: "Safari"
        }
    }

    func currentPage(in appURL: URL, requestingPermission: Bool) async throws -> ColorTarget? {
        let tabURL = switch self {
        case .chrome: "URL of active tab of front window"
        case .safari: "URL of current tab of front window"
        }
        let source = """
        if application "__APPLICATION_PATH__" is not running then return ""
        tell application "__APPLICATION_PATH__"
            if (count of windows) is 0 then return ""
            set address to \(tabURL)
            if address is missing value then return ""
            if (length of address) > 2048 then return ""
            return address as text
        end tell
        """
        let output = try await AppleScriptRunner.read(
            source, applicationURL: appURL, timeout: requestingPermission ? 60 : 4
        )
        return ColorTarget.page(output)
    }
}
