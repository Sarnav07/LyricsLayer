import Foundation
import LyricLayerCore
import Testing

@Test func playbackOutputPreservesUnicodeAndConvertsBothMilliseconds() throws {
    let reading = try #require(PlaybackReading(scriptOutput: [
        "playing", "spotify:track:demo", "नदी, again", "Artist", "Album", "238341", "120165"
    ].joined(separator: "\u{001f}") + "\n"))
    guard case .active(let sample) = reading else {
        Issue.record("Expected an active track")
        return
    }
    #expect(sample.track.title == "नदी, again")
    #expect(sample.track.duration == 238.341)
    #expect(sample.position == 120.165)
    #expect(sample.track.supportsLookup)
    #expect(PlaybackReading(scriptOutput: "closed\n") == .closed)
    #expect(PlaybackReading(scriptOutput: "changing") == .changing)
    #expect(PlaybackReading(scriptOutput: "idle") == .idle)
    #expect(PlaybackReading(scriptOutput: "playing\u{001f}invalid") == nil)
}

@Test func clockFreezesOnPauseAndReanchorsAcrossBackwardAndForwardSeeks() throws {
    func sample(_ position: String, state: String = "playing") throws -> PlaybackSample {
        let output = [state, "spotify:track:demo", "Title", "Artist", "", "90000", position]
            .joined(separator: "\u{001f}")
        guard case .active(let sample) = try #require(PlaybackReading(scriptOutput: output)) else {
            throw TestError.missingSample
        }
        return sample
    }

    var clock = PlaybackClock()
    clock.update(try sample("8000"), at: 100)
    #expect(clock.position(at: 100.5) == 8.5)
    clock.update(try sample("8500", state: "paused"), at: 100.5)
    #expect(clock.position(at: 118) == 8.5)
    clock.update(try sample("2000", state: "paused"), at: 118)
    #expect(clock.position(at: 119) == 2)
    clock.update(try sample("67000"), at: 120)
    #expect(clock.position(at: 121) == 68)
    #expect(clock.position(at: 150) == 90)
    clock.reset()
    #expect(clock.position(at: 151) == nil)
}

@Test func linesRespectTimestampOrderRepeatsOffsetsAndInstrumentalGaps() throws {
    let timeline = try #require(LyricTimeline(lrc: """
    [ar:Example]
    [00:08.00][00:18.000] <00:08.00>One
    [00:12.0]
    [00:07:050] Before
    [00:18.00] Two
    [offset:+500]
    """))
    #expect(timeline.lines.map(\.text) == ["Before", "One", "", "One\nTwo"])
    #expect(timeline.lyrics(at: 6).current == nil)
    #expect(timeline.lyrics(at: 6).next == "Before")
    #expect(timeline.lyrics(at: 7.5).current == "One")
    #expect(timeline.lyrics(at: 7.5, adjustment: -0.1).current == "Before")
    #expect(timeline.lyrics(at: 12).current == nil)
    #expect(timeline.lyrics(at: 12).next == "One\nTwo")
    #expect(timeline.lyrics(at: 17.6).current == "One\nTwo")
    #expect(timeline.lyrics(at: 17.6).next == nil)
    #expect(LyricTimeline(lrc: "[ar:Example]\n[00:03.00]") == nil)
    #expect(LyricTimeline(lrc: "[00:65.00]Invalid") == nil)
}

@Test func manualPresetWinsUntilAutoReturnsAndDeletionClearsRules() throws {
    var config = Preferences()
    let defaultPreset = config.presets[0]
    let card = config.presets[1]
    let hidden = config.presets[2]
    config.appRules["test.editor"] = AppRule(name: "Editor", presetID: card.id)
    #expect(config.resolvedPreset(for: "test.editor") == card)
    #expect(config.resolvedPreset(for: "test.browser") == defaultPreset)

    config.manualPresetID = hidden.id
    #expect(config.resolvedPreset(for: "test.editor") == hidden)
    #expect(config.resolvedPreset(for: "test.browser") == hidden)
    let restored = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(config))
    #expect(restored == config)
    config.manualPresetID = nil

    #expect(config.resolvedPreset(for: "test.editor") == card)
    config.removePreset(card.id)
    #expect(config.appRules["test.editor"] == nil)
    #expect(config.resolvedPreset(for: "test.editor") == defaultPreset)
}

@Test func placementClampsToDisplayIncludingDisplaysLeftOfMain() {
    let placement = OverlayPlacement(displayID: 4, x: 1.3, y: -0.3)
    let display = CGRect(x: -1200, y: -45, width: 1200, height: 780)
    #expect(placement.origin(in: display, for: CGSize(width: 350, height: 120)) == CGPoint(x: -350, y: -45))
}

private enum TestError: Error {
    case missingSample
}
