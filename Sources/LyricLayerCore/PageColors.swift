import Foundation

public struct ColorTarget: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let name: String

    public static func app(id: String, name: String) -> Self {
        Self(id: "app:" + id, name: name)
    }

    public static func page(_ address: String) -> Self? {
        guard let url = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }

        var canonical = URLComponents()
        canonical.scheme = scheme
        canonical.host = host
        if let port = url.port, port != (scheme == "https" ? 443 : 80) { canonical.port = port }
        canonical.percentEncodedPath = url.percentEncodedPath.isEmpty ? "/" : url.percentEncodedPath
        guard let key = canonical.string else { return nil }
        let label = (canonical.host ?? host) + (canonical.port.map { ":\($0)" } ?? "") + canonical.percentEncodedPath
        return Self(id: "page:" + key, name: label)
    }
}

public struct LyricColorChoice: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var color: TextColor

    public init(id: UUID = UUID(), name: String, color: TextColor) {
        self.id = id
        self.name = name
        self.color = color
    }
}

public struct PageColorRule: Codable, Equatable, Sendable {
    public let target: ColorTarget
    public var choices: [LyricColorChoice] = []
    public var defaultID: UUID?

    public init(target: ColorTarget) {
        self.target = target
    }

    public var defaultColor: LyricColorChoice? {
        choices.first { $0.id == defaultID }
    }

    public mutating func saveAs(name: String, color: TextColor) -> UUID {
        let choice = LyricColorChoice(name: name, color: color)
        if choices.isEmpty { defaultID = choice.id }
        choices.append(choice)
        return choice.id
    }

    public mutating func delete(_ id: UUID) {
        choices.removeAll { $0.id == id }
        if defaultID == id { defaultID = nil }
    }
}

public struct PageColorPreferences: Codable, Equatable, Sendable {
    public var rules: [String: PageColorRule] = [:]
    public var enabledBrowsers: Set<String> = []

    public init() {}

    public func color(for page: ColorTarget?, app: ColorTarget?) -> LyricColorChoice? {
        page.flatMap { rules[$0.id]?.defaultColor } ?? app.flatMap { rules[$0.id]?.defaultColor }
    }
}
