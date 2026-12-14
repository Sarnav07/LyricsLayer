import Foundation
@testable import LyricLayer
import LyricLayerCore
import Testing

@Test func lookupEncodesTrackMetadataAndParsesSyncedResult() async throws {
    let track = try fixtureTrack(id: "spotify:track:demo")
    let provider = LyricsProvider(session: fixtureSession(), baseURL: URL(string: "https://fixture.invalid/timed")!)
    guard case .timed(let timeline) = try await provider.lyrics(for: track) else {
        Issue.record("Expected matching timed lyrics")
        return
    }
    #expect(timeline.lyrics(at: 9).current == "Fixture line")
}

@Test func lookupHandlesMissingLyricsAndHonorsRateLimitAcrossTracks() async throws {
    let original = try fixtureTrack(id: "spotify:track:one")
    let next = try fixtureTrack(id: "spotify:track:two")
    let missing = LyricsProvider(session: fixtureSession(), baseURL: URL(string: "https://fixture.invalid/missing")!)
    #expect(try await missing.lyrics(for: original) == .missing)

    let throttled = LyricsProvider(session: fixtureSession(), baseURL: URL(string: "https://fixture.invalid/throttled")!)
    var nextAllowed: Date?
    do {
        _ = try await throttled.lyrics(for: original)
        Issue.record("Expected the provider to reject a throttled request")
    } catch LyricsLookupError.retryAfter(let date) {
        #expect(date.timeIntervalSinceNow > 50)
        nextAllowed = date
    }
    do {
        _ = try await throttled.lyrics(for: next)
        Issue.record("Expected the existing cooldown to apply to another track")
    } catch LyricsLookupError.retryAfter(let date) {
        #expect(date == nextAllowed)
    }
}

private func fixtureSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [FixtureProtocol.self]
    return URLSession(configuration: config)
}

private func fixtureTrack(id: String) throws -> Track {
    let output = ["playing", id, "A+B", "A & B", "Album", "238341", "120165"]
        .joined(separator: "\u{001f}")
    guard case .active(let sample) = try #require(PlaybackReading(scriptOutput: output)) else {
        throw URLError(.cannotDecodeContentData)
    }
    return sample.track
}

private final class FixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        var status = 404
        var body = ""
        var headers = ["Content-Type": "application/json"]
        switch url.path {
        case "/timed":
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)
            if query?.percentEncodedQuery?.contains("track_name=A%2BB") == true,
               query?.queryItems?.contains(URLQueryItem(name: "artist_name", value: "A & B")) == true,
               query?.queryItems?.contains(URLQueryItem(name: "duration", value: "238")) == true {
                status = 200
                body = #"{"instrumental":false,"syncedLyrics":"[00:09.00]Fixture line"}"#
            } else {
                status = 400
            }
        case "/throttled":
            status = 429
            headers["Retry-After"] = "60"
        default:
            break
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
