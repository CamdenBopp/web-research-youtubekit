# WebResearchYouTubeKit

Optional YouTube caption support for [WebResearch](https://github.com/CamdenBopp/web-research), using [b5i/YouTubeKit](https://github.com/b5i/YouTubeKit) 2.8+.

This adapter is a separate Swift package so installing core WebResearch never resolves or links YouTubeKit. Apps opt in by adding this package and passing its provider to a page session or research service. An existing compatible b5i/YouTubeKit dependency can be shared through SwiftPM's normal version resolution.

## Install

```swift
.package(url: "https://github.com/CamdenBopp/web-research-youtubekit.git", from: "0.1.0")
```

Add the `WebResearchYouTubeKit` product to your app target. This package requires Swift 6+, macOS 14+, iOS 17+, or visionOS 1+, matching WebResearch. The core package remains usable on its own.

## Use

```swift
import Foundation
import WebResearchYouTubeKit

let captions = YouTubeKitTranscriptProvider(preferredLanguages: ["en", "fr"])
let pages = PageSession(transcriptProvider: captions)
let page = try await pages.fetch(URL(string: "https://www.youtube.com/watch?v=aircAruvnKk")!)
print(page.text)

let service = OllamaWebSearchService(transcriptProvider: captions)
// Use service.stream(...) for model-assisted research with the same caption provider.
```

The adapter re-exports BrowserKit, so its page/session/provider APIs are available from this import. Existing apps can continue to import the core `WebResearch` product separately.

`PageSession` caches successful results. `PageFetch.fetch(url, transcriptProvider: captions)` is also supported for a single fetch. Installing the library alone does not enable it; the application explicitly injects the provider.

The adapter chooses preferred languages, favors manual/source tracks within a language, and tries up to three tracks when a request fails or returns no text. Core validates video identity, renders timestamp links, labels automatic/translated tracks, and falls back to the description with a reason when no usable captions are retrieved. Watch, youtu.be, shorts, embed, and live URLs are recognized.

## Request configuration and availability

Live validation recovered **286 English caption segments** for the public sample video, then fetched a timestamped transcript through `PageSession`. The adapter uses YouTubeKit's player metadata request and its public metadata/caption decoders, avoiding an unrelated download-format/player-JavaScript dependency in the SDK's normal video-info path.

YouTube can still advertise tracks without serving caption text. Empty advertised tracks produce an availability error; core falls back to the description with that reason.

Apps with existing YouTubeKit request configuration can apply it to each fresh SDK model:

```swift
let captions = YouTubeKitTranscriptProvider { model in
    // Set your app's YouTubeKit custom headers, visitor data, or request settings.
    model.selectedLocale = "en-US"
}
```

The `configureModel` closure runs before each metadata/caption request. It can configure the SDK's public `customHeaders` and other request settings. YouTubeKit handles caption retrieval and XML decoding; this adapter maps its public response types into WebResearch's dependency-independent transcript model.

## Validation

```sh
swift test
WEB_RESEARCH_YOUTUBE_LIVE=1 swift test --filter TranscriptAdapterTests.testLiveYouTubeKitTranscript
# Optionally set WEB_RESEARCH_YOUTUBE_VIDEO_ID to a different public video ID.
```

Eight deterministic tests pass, including an HTTP-to-SDK-to-PageSession integration test with a local fixture server. The opt-in live test also passed with 286 English caption segments. The live test is skipped by default and asserts that a nonempty transcript is returned when explicitly enabled; it can fail when YouTube does not serve captions. Tests cover the real SDK's caption XML decoder, metadata/segment mapping, language/manual-track selection, track fallback, empty responses, and video identity. Core has separate tests for transcript rendering, caching, URL handling, and description fallback.

## License

Original adapter and test code is MIT licensed; see [LICENSE](LICENSE). Dependencies keep their respective terms: YouTubeKit is MIT licensed, and WebResearch has MIT original code plus AGPL FiveFilters-derived components and other preserved upstream licenses. Linking the combined BrowserKit/WebResearch functionality requires compliance with its applicable AGPL terms; see the core repository's [license map](https://github.com/CamdenBopp/web-research/blob/main/LICENSE).
