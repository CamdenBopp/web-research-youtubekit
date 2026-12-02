// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Camden Bopp
import Foundation
import BrowserKit
import HTMLDOM
@preconcurrency import YouTubeKit

/// Opt-in bridge to b5i/YouTubeKit. The core package never imports YouTubeKit.
public struct YouTubeKitTranscriptProvider: YouTubeTranscriptProvider {
    private let preferredLanguages: [String]
    private let client: any CaptionClient

    /// Configure a fresh YouTubeKit model for each request when the app uses
    /// custom headers, visitor data, or another YouTubeKit request setting.
    public init(preferredLanguages: [String] = ["en"],
                configureModel: @escaping @Sendable (YouTubeModel) -> Void = { _ in }) {
        self.init(preferredLanguages: preferredLanguages, client: LiveCaptionClient(configureModel: configureModel))
    }

    init(preferredLanguages: [String], client: any CaptionClient) {
        self.preferredLanguages = preferredLanguages
        self.client = client
    }

    public func transcript(for videoID: String) async throws -> YouTubeTranscript? {
        try Task.checkCancellation()
        let info = try await client.info(videoID: videoID)
        guard info.videoId == nil || info.videoId == videoID else { throw AdapterError.wrongVideo }
        let tracks = info.captions.enumerated().sorted { lhs, rhs in
            let left = trackRank(lhs.element), right = trackRank(rhs.element)
            return left == right ? lhs.offset < rhs.offset : left < right
        }
        var lastError: (any Error)?
        for (_, track) in tracks.prefix(3) {
            try Task.checkCancellation()
            do {
                let response = try await client.captions(track: track)
                try Task.checkCancellation()
                let segments = response.captionParts.compactMap { part -> YouTubeTranscript.Segment? in
                    let text = part.text.decodingHTMLEntities().trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty, part.startTime.isFinite, part.startTime >= 0,
                          part.duration.isFinite else { return nil }
                    return .init(text: text, startTime: part.startTime, duration: max(0, part.duration))
                }
                guard !segments.isEmpty else { continue }
                return YouTubeTranscript(videoID: videoID, title: info.title, author: info.channel?.name,
                                         languageCode: track.languageCode, isAutomaticallyGenerated: Self.isAutomatic(track),
                                         isTranslated: track.isTranslated, source: "youtubekit", segments: segments)
            } catch is CancellationError { throw CancellationError() }
            catch { lastError = error }
        }
        if let lastError { throw lastError }
        if !tracks.isEmpty { throw AdapterError.emptyResponse }
        return nil
    }

    private func trackRank(_ track: YTCaption) -> Int {
        let code = track.languageCode.lowercased()
        let base = code.split(separator: "-").first.map(String.init) ?? code
        let language = preferredLanguages.enumerated().compactMap { index, preference -> Int? in
            let value = preference.lowercased()
            if value == code { return index * 2 }
            return value.split(separator: "-").first.map(String.init) == base ? index * 2 + 1 : nil
        }.min() ?? (preferredLanguages.count * 2 + 1)
        return language * 4 + (track.isTranslated ? 2 : 0) + (Self.isAutomatic(track) ? 1 : 0)
    }

    private static func isAutomatic(_ track: YTCaption) -> Bool {
        URLComponents(url: track.url, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == "kind" && $0.value == "asr" } == true
    }

    enum AdapterError: LocalizedError {
        case wrongVideo, emptyResponse
        var errorDescription: String? {
            switch self {
            case .wrongVideo: return "YouTubeKit returned metadata for another video."
            case .emptyResponse: return "YouTube advertised captions but returned empty caption responses. App-specific YouTubeKit request configuration may be needed."
            }
        }
    }
}

protocol CaptionClient: Sendable {
    func info(videoID: String) async throws -> VideoInfosResponse
    func captions(track: YTCaption) async throws -> VideoCaptionsResponse
}

struct LiveCaptionClient: CaptionClient {
    let configureModel: @Sendable (YouTubeModel) -> Void
    private func model() -> YouTubeModel {
        let model = YouTubeModel()
        configureModel(model)
        return model
    }
    func info(videoID: String) async throws -> VideoInfosResponse {
        try await CaptionMetadataResponse.sendThrowingRequest(youtubeModel: model(), data: [.query: videoID]).info
    }
    func captions(track: YTCaption) async throws -> VideoCaptionsResponse {
        try await YTVideo.getCaptionsThrowing(youtubeModel: model(), captionType: track)
    }
}

/// Caption metadata does not require downloading/decrypting media formats.
/// Use YouTubeKit's player request and its public metadata decoder directly.
private struct CaptionMetadataResponse: YouTubeResponse {
    static let headersType: HeaderTypes = .videoInfos
    static let parametersValidationList = VideoInfosResponse.parametersValidationList
    let info: VideoInfosResponse
    static func decodeJSON(json: YouTubeKit.JSON) throws -> CaptionMetadataResponse {
        CaptionMetadataResponse(info: try VideoInfosResponse.decodeJSON(json: json))
    }
}
