import Foundation

public struct LyricLine: Equatable, Sendable {
    public let time: TimeInterval
    public let text: String
}

public struct LyricTimeline: Equatable, Sendable {
    public let lines: [LyricLine]
    private let fileOffset: TimeInterval
    private let followingLineIndices: [Int?]

    public init?(lrc: String) {
        let timestamp = /\[(\d{1,4}):(\d{2})(?:[.:](\d{1,3}))?\]/
        let offsetTag = /(?i)^\[offset:\s*([+-]?\d+)\s*\]$/
        let wordTag = /<\d{1,4}:\d{2}(?:[.:]\d{1,3})?>/
        var parsed: [LyricLine] = []
        var offset: TimeInterval = 0

        for rawLine in lrc.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{FEFF}")))
            if let tag = line.wholeMatch(of: offsetTag), let milliseconds = Int(tag.1) {
                offset = Double(milliseconds) / 1000
                continue
            }

            var remainder = line[...]
            var times: [TimeInterval] = []
            while let match = remainder.prefixMatch(of: timestamp) {
                remainder = remainder[match.range.upperBound...]
                guard let minutes = Int(match.1), let seconds = Int(match.2), seconds < 60 else { continue }
                let fraction = match.3.flatMap { Double("0." + $0) } ?? 0
                times.append(Double(minutes * 60 + seconds) + fraction)
            }

            let text = remainder.replacing(wordTag, with: "").trimmingCharacters(in: .whitespaces)
            parsed.append(contentsOf: times.map { LyricLine(time: $0, text: text) })
        }

        guard parsed.contains(where: { !$0.text.isEmpty }) else { return nil }
        var merged: [LyricLine] = []
        for line in parsed.sorted(by: { $0.time < $1.time }) {
            if let last = merged.last, last.time == line.time {
                guard !line.text.isEmpty, last.text != line.text else { continue }
                let text = last.text.isEmpty ? line.text : last.text + "\n" + line.text
                merged[merged.count - 1] = LyricLine(time: last.time, text: text)
            } else {
                merged.append(line)
            }
        }

        var next: Int?
        var indices = Array<Int?>(repeating: nil, count: merged.count)
        for index in merged.indices.reversed() {
            indices[index] = next
            if !merged[index].text.isEmpty { next = index }
        }

        self.lines = merged
        self.fileOffset = offset
        self.followingLineIndices = indices
    }

    public func lyrics(at position: TimeInterval, adjustment: TimeInterval = 0) -> (current: String?, next: String?) {
        let adjusted = position + fileOffset + adjustment
        var lower = 0
        var upper = lines.count
        while lower < upper {
            let mid = lower + (upper - lower) / 2
            if lines[mid].time <= adjusted {
                lower = mid + 1
            } else {
                upper = mid
            }
        }

        guard lower > 0 else {
            return (nil, lines.first(where: { !$0.text.isEmpty })?.text)
        }
        let index = lower - 1
        let current = lines[index].text
        return (current.isEmpty ? nil : current, followingLineIndices[index].map { lines[$0].text })
    }

    public var plainText: String {
        lines.map(\.text).joined(separator: "\n")
    }
}

public enum LyricsResult: Equatable, Sendable {
    case timed(LyricTimeline)
    case plain(String)
    case instrumental
    case missing
}
