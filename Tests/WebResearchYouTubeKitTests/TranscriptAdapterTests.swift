// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Camden Bopp
import Foundation
import XCTest
import BrowserKit
@preconcurrency import YouTubeKit
@testable import WebResearchYouTubeKit

final class TranscriptAdapterTests: XCTestCase {
    private let videoID = "aircAruvnKk"
    private func track(_ name: String, language: String = "en", automatic: Bool = false, translated: Bool = false) -> YTCaption {
        YTCaption(languageCode: language, languageName: name,
                  url: URL(string: "https://www.youtube.com/api/timedtext?name=" + name + (automatic ? "&kind=asr" : ""))!,
                  isTranslated: translated)
    }
    private func info(_ tracks: [YTCaption], id: String = "aircAruvnKk") -> VideoInfosResponse {
        VideoInfosResponse(captions: tracks, channel: .init(channelId: "channel", name: "Test channel"), title: "Test video", videoId: id)
    }
    private var captions: VideoCaptionsResponse {
        VideoCaptionsResponse(captionParts: [.init(text: "Fish &amp; chips", startTime: 1.25, duration: 2.5)])
    }
    func testPrefersManualCaptionInPreferredLanguageAndMapsMetadata() async throws {
        let automatic = track("automatic", automatic: true)
        let french = track("french", language: "fr")
        let manual = track("manual")
        let client = FakeClient(info: info([automatic, french, manual]), results: [manual.url: captions])
        let transcript = try await YouTubeKitTranscriptProvider(preferredLanguages: ["en"], client: client).transcript(for: videoID)
        let result = try XCTUnwrap(transcript)
        XCTAssertEqual(result.languageCode, "en")
        XCTAssertEqual(result.title, "Test video")
        XCTAssertEqual(result.author, "Test channel")
        XCTAssertFalse(result.isAutomaticallyGenerated)
        XCTAssertEqual(result.source, "youtubekit")
        XCTAssertEqual(result.segments.first?.text, "Fish & chips")
        XCTAssertEqual(result.segments.first?.startTime, 1.25)
        let requested = await client.requested
        XCTAssertEqual(requested, [manual.url])
    }
    func testAutomaticCaptionIsLabeledAndSecondTrackCanRecoverAfterFailure() async throws {
        let manual = track("manual"), automatic = track("automatic", automatic: true)
        let client = FakeClient(info: info([manual, automatic]), results: [automatic.url: captions], failures: [manual.url])
        let result = try await YouTubeKitTranscriptProvider(preferredLanguages: ["en"], client: client).transcript(for: videoID)
        XCTAssertTrue(result?.isAutomaticallyGenerated == true)
        let requested = await client.requested
        XCTAssertEqual(requested.count, 2)
    }
    func testEmptyCaptionTrackFallsBackToNextTrack() async throws {
        let empty = track("empty"), translated = track("translated", translated: true)
        let client = FakeClient(info: info([empty, translated]), results: [empty.url: .init(captionParts: []), translated.url: captions])
        let result = try await YouTubeKitTranscriptProvider(preferredLanguages: ["en"], client: client).transcript(for: videoID)
        XCTAssertTrue(result?.isTranslated == true)
    }
    func testNoCaptionTracksReturnsNil() async throws {
        let client = FakeClient(info: info([]), results: [:])
        let result = try await YouTubeKitTranscriptProvider(preferredLanguages: ["en"], client: client).transcript(for: videoID)
        XCTAssertNil(result)
    }
    func testMetadataForAnotherVideoIsRejected() async throws {
        let client = FakeClient(info: info([], id: "other-video"), results: [:])
        do {
            _ = try await YouTubeKitTranscriptProvider(preferredLanguages: ["en"], client: client).transcript(for: videoID)
            XCTFail("Expected video ID validation")
        } catch { XCTAssertTrue(error.localizedDescription.contains("another video")) }
    }
    func testAdvertisedButEmptyCaptionsReportAvailabilityFailure() async throws {
        let selected = track("empty")
        let client = FakeClient(info: info([selected]), results: [:])
        do {
            _ = try await YouTubeKitTranscriptProvider(preferredLanguages: ["en"], client: client).transcript(for: videoID)
            XCTFail("Advertised tracks with empty responses are an availability failure")
        } catch { XCTAssertTrue(error.localizedDescription.contains("empty caption responses")) }
    }
    func testYouTubeKitDecodesCaptionXMLTimestamps() throws {
        let xml = #"<transcript><text start="1.25" dur="2.5">First caption</text><text start="4" dur="1">Second caption</text></transcript>"#
        let response = try VideoCaptionsResponse.decodeData(data: Data(xml.utf8))
        XCTAssertEqual(response.captionParts.count, 2)
        XCTAssertEqual(response.captionParts.first?.startTime, 1.25)
        XCTAssertEqual(response.captionParts.last?.text, "Second caption")
    }
    func testRealSDKRequestsDecodeCaptionsThroughPageSession() async throws {
        #if os(macOS)
        let server = Process()
        let output = Pipe()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = ["-u", "-c", #"""
        import json
        from http.server import BaseHTTPRequestHandler, HTTPServer
        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args): pass
            def do_GET(self):
                if self.path.startswith('/captions'):
                    body=b'<transcript><text start="2.5" dur="3">Real SDK caption pipeline.</text></transcript>'
                    mime='application/xml'
                else:
                    body=json.dumps({'playabilityStatus':{'status':'OK'},'videoDetails':{'videoId':'aircAruvnKk','title':'SDK integration','author':'Test channel','channelId':'channel'},'captions':{'playerCaptionsTracklistRenderer':{'captionTracks':[{'baseUrl':'http://127.0.0.1:'+str(self.server.server_port)+'/captions','languageCode':'en','name':{'simpleText':'English'}}]}}}).encode()
                    mime='application/json'
                self.send_response(200)
                self.send_header('Content-Type',mime)
                self.send_header('Content-Length',str(len(body)))
                self.end_headers()
                self.wfile.write(body)
        server=HTTPServer(('127.0.0.1',0),Handler)
        print(server.server_port,flush=True)
        server.serve_forever()
        """#]
        server.standardOutput = output
        server.standardError = Pipe()
        try server.run()
        defer { if server.isRunning { server.terminate(); server.waitUntilExit() } }
        let data = output.fileHandleForReading.availableData
        let port = try XCTUnwrap(Int(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
        let base = "http://127.0.0.1:\(port)/info"
        let provider = YouTubeKitTranscriptProvider { model in
            model.customHeaders[.videoInfos] = HeadersList(url: URL(string: base)!, method: .GET,
                headers: [.init(name: "Accept", content: "application/json")], parameters: [])
        }
        let page = try await PageSession(transcriptProvider: provider).fetch(URL(string: "https://www.youtube.com/watch?v=aircAruvnKk")!)
        XCTAssertTrue(page.text.contains("transcript/youtubekit"), String(page.text.prefix(1500)))
        XCTAssertTrue(page.text.contains("[00:02](https://www.youtube.com/watch?v=aircAruvnKk&t=2s) Real SDK caption pipeline."))
        XCTAssertTrue(page.text.contains("SDK integration"))
        #else
        throw XCTSkip("Local HTTP fixture server runs on macOS")
        #endif
    }

    func testLiveYouTubeKitTranscript() async throws {
        guard ProcessInfo.processInfo.environment["WEB_RESEARCH_YOUTUBE_LIVE"] == "1" else { throw XCTSkip("Opt-in live YouTube captions") }
        let liveID = ProcessInfo.processInfo.environment["WEB_RESEARCH_YOUTUBE_VIDEO_ID"] ?? videoID
        let result = try await YouTubeKitTranscriptProvider().transcript(for: liveID)
        let transcript = try XCTUnwrap(result, "YouTube returned no readable caption tracks")
        XCTAssertFalse(transcript.segments.isEmpty)
        print("LIVE_TRANSCRIPT language=\(transcript.languageCode ?? "unknown") segments=\(transcript.segments.count)")
        let page = try await PageSession(transcriptProvider: YouTubeKitTranscriptProvider()).fetch(URL(string: "https://www.youtube.com/watch?v=" + liveID)!)
        XCTAssertTrue(page.text.contains("kind: \"transcript\""))
        XCTAssertTrue(page.text.contains("transcript/youtubekit"))
        print("LIVE_PAGE characters=\(page.text.count)")
    }

    private actor FakeClient: CaptionClient {
        let video: VideoInfosResponse
        let results: [URL: VideoCaptionsResponse]
        let failures: Set<URL>
        var requested: [URL] = []
        init(info: VideoInfosResponse, results: [URL: VideoCaptionsResponse], failures: Set<URL> = []) {
            self.video = info; self.results = results; self.failures = failures
        }
        func info(videoID: String) async throws -> VideoInfosResponse { video }
        func captions(track: YTCaption) async throws -> VideoCaptionsResponse {
            requested.append(track.url)
            if failures.contains(track.url) { throw URLError(.cannotLoadFromNetwork) }
            return results[track.url] ?? .init(captionParts: [])
        }
    }
}
