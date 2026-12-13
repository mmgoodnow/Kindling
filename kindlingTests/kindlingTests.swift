import AVFoundation
import CoreGraphics
import Foundation
import KindlingUI
import SwiftData
import SwiftUI
import XCTest

@testable import Kindling

private actor AsyncCallCounter {
  private(set) var value = 0

  func increment() {
    value += 1
  }
}

private final class UnauthorizedURLProtocol: URLProtocol, @unchecked Sendable {
  override class func canInit(with request: URLRequest) -> Bool {
    true
  }

  override class func canonicalRequest(for request: URLRequest) -> URLRequest {
    request
  }

  override func startLoading() {
    guard let url = request.url,
      let response = HTTPURLResponse(
        url: url,
        statusCode: 401,
        httpVersion: "HTTP/1.1",
        headerFields: ["Content-Type": "application/json"]
      )
    else {
      client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
      return
    }

    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data())
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}

private final class CoverLibraryURLProtocol: URLProtocol, @unchecked Sendable {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let response = HTTPURLResponse(
      url: request.url!, statusCode: 200, httpVersion: nil,
      headerFields: ["Content-Type": "application/json"])!
    let json =
      #"{"jsonrpc":"2.0","id":1,"result":{"items":[{"id":1,"title":"Test","author":"Author","coverUrl":"/covers/1.jpg?v=2026-11-03T00%3A00%3A00Z","addedAt":"2026-11-03T00:00:00Z","updatedAt":"2026-11-03T00:00:00Z","series":[],"audioStatus":"ready","ebookStatus":"missing","status":"ready"}]}}"#
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(json.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

@MainActor
final class kindlingTests: XCTestCase {
  private let resumePositionKeyPrefix = "audioPlayer.resumePosition."

  func testKindleActionExplainsMissingEbookAndOnlyExportsAnAvailableFile() {
    var exported: [Int] = []
    let export: (PodiblePlaybackEbook) -> Void = { exported.append($0.assetId) }
    let address = "reader@kindle.com"
    let missing = KindleAction(ebook: nil, emailAddress: address, export: export)
    XCTAssertNil(missing.send)
    XCTAssertEqual(missing.disabledReason, "Ebook unavailable")

    let ebook = PodiblePlaybackEbook(
      assetId: 42, downloadUrl: "/book.epub", mimeType: "application/epub+zip", sizeBytes: 123)
    let offline = KindleAction(ebook: ebook, emailAddress: address, export: nil)
    XCTAssertNil(offline.send)
    XCTAssertEqual(offline.disabledReason, "Connect to Podible to use Kindle")
    let unconfigured = KindleAction(ebook: ebook, emailAddress: "  ", export: export)
    XCTAssertNil(unconfigured.send)
    XCTAssertEqual(unconfigured.disabledReason, "Add your Kindle email address in Settings")

    let available = KindleAction(ebook: ebook, emailAddress: address, export: export)
    XCTAssertNil(available.disabledReason)
    XCTAssertTrue(exported.isEmpty)
    available.send?()
    XCTAssertEqual(exported, [42])
  }

  #if os(macOS)
    func testSwipeHistoryRestoresEveryLevelAfterBackAndNativePop() {
      var history = LibraryNavigationHistory()
      let shelf = LibraryNavigationRoute.homeRail(.newOnPodible)
      let book = LibraryNavigationRoute.localBook("42")
      history.path.append(shelf)
      history.path.append(book)
      history.path.append(LibraryNavigationRoute.settings)
      history.go(.back)
      XCTAssertEqual(history.path, NavigationPath([shelf, book]))
      history.path.removeLast(2)
      history.go(.back)
      XCTAssertTrue(history.path.isEmpty)
      history.go(.forward)
      XCTAssertEqual(history.path, NavigationPath([shelf]))
      history.go(.forward)
      history.go(.forward)
      history.go(.forward)
      XCTAssertEqual(history.path, NavigationPath([shelf, book, .settings]))
      XCTAssertFalse(history.canGo(.forward))
    }

    func testSwipeHistoryReplacesForwardBranchOnNewNavigation() {
      var history = LibraryNavigationHistory()
      history.path.append(LibraryNavigationRoute.localBook("old"))
      history.go(.back)
      history.path.append(LibraryNavigationRoute.localBook("new"))
      XCTAssertFalse(history.canGo(.forward))
      history.go(.back)
      history.go(.forward)
      XCTAssertEqual(history.path, NavigationPath([LibraryNavigationRoute.localBook("new")]))
    }

    func testPageSwipesIgnoreVerticalMotionAndRespectLayoutDirection() {
      XCTAssertEqual(PageDirection(x: 1, y: 0, rightToLeft: false), .back)
      XCTAssertEqual(PageDirection(x: -1, y: 0, rightToLeft: false), .forward)
      XCTAssertEqual(PageDirection(x: 7, y: 1, rightToLeft: true), .forward)
      XCTAssertNil(PageDirection(x: 0, y: 0, rightToLeft: false))
      XCTAssertNil(PageDirection(x: 1, y: -3, rightToLeft: false))
    }
  #endif

  func testLibraryResponsePreservesRelativeCoverQuery() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [CoverLibraryURLProtocol.self]
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    let client = PodibleClient(
      rpcURL: URL(string: "https://podible.example/rpc")!,
      accessToken: "test-token", session: session)
    let items = try await client.fetchLibraryItems()
    let path = try XCTUnwrap(items.first?.bookImagePath)
    let url = try XCTUnwrap(URL(string: path))
    XCTAssertEqual(url.host, "podible.example")
    XCTAssertEqual(
      URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "v" }?
        .value,
      "2026-11-03T00:00:00Z")
  }

  func testCoverCacheRevisionPreservesServerVersion() throws {
    let url = try XCTUnwrap(
      remoteLibraryAssetURL(
        baseURLString: "https://podible.example/rpc",
        path: "/covers/1.jpg?v=2026-11-03T00%3A00%3A00Z",
        versionToken: "123"))
    let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    XCTAssertEqual(query.first { $0.name == "v" }?.value, "2026-11-03T00:00:00Z")
    XCTAssertEqual(query.first { $0.name == "kindling_revision" }?.value, "123")
    let legacy = try XCTUnwrap(
      remoteLibraryAssetURL(
        baseURLString: "https://podible.example/rpc", path: "/covers/1.jpg", versionToken: "123"))
    XCTAssertFalse(
      URLComponents(url: legacy, resolvingAgainstBaseURL: false)!.queryItems!.contains {
        $0.name == "v"
      })
  }

  func testCoverRedirectRestoresOnlySameOriginAuthorization() throws {
    let source = URL(string: "https://podible.example/covers/1.jpg?v=old")!
    let rpc = "https://podible.example/rpc"
    for (destination, expected) in [
      ("https://podible.example/covers/1.jpg?v=new", "Bearer test-token" as String?),
      ("https://other.example/cover.jpg", nil),
      ("http://podible.example/cover.jpg", nil),
      ("https://podible.example:8443/cover.jpg", nil),
    ] {
      var request = URLRequest(url: URL(string: destination)!)
      request.setValue("Bearer stale-token", forHTTPHeaderField: "Authorization")
      let redirected = AuthenticatedRemoteImageRequest.redirectedRequest(
        request, from: source, rpcURLString: rpc, accessToken: "test-token")
      XCTAssertEqual(redirected.value(forHTTPHeaderField: "Authorization"), expected)
    }
    let request = URLRequest(url: source)
    XCTAssertNil(
      AuthenticatedRemoteImageRequest.redirectedRequest(
        request, from: URL(string: "https://other.example/"), rpcURLString: rpc,
        accessToken: "test-token"
      ).value(forHTTPHeaderField: "Authorization"))
  }

  func testBookRemainingTimeUsesPlaybackSpeedAndHandlesUnknownDuration() {
    XCTAssertEqual(
      playbackBookRemainingText(time: 3600, duration: 10800, rate: 1), "2 hr left in book at 1×")
    XCTAssertEqual(
      playbackBookRemainingText(time: 0, duration: 9360, rate: 1.3), "2 hr left in book at 1.3×")
    XCTAssertEqual(
      playbackBookRemainingText(time: 0, duration: 3661, rate: 1), "1 hr 2 min left in book at 1×")
    XCTAssertEqual(
      playbackBookRemainingText(time: 0, duration: 25, rate: 1), "1 min left in book at 1×")
    XCTAssertEqual(playbackBookRemainingText(time: 600, duration: 600, rate: 1), "Book finished")
    XCTAssertNil(playbackBookRemainingText(time: 0, duration: 0, rate: 1))
    XCTAssertNil(playbackBookRemainingText(time: .nan, duration: 600, rate: 1))
  }

  func testBuildMetadataDecodesGeneratedPropertyList() throws {
    let values: [String: Any] = [
      "buildTimestamp": "2026-08-16T19:30:00Z",
      "configuration": "Debug",
      "commitSHA": "0123456789abcdef0123456789abcdef01234567",
      "shortSHA": "01234567",
      "branch": "main",
      "author": "Test Author",
      "commitTimestamp": "2026-08-16T18:15:00-07:00",
      "commitSubject": "Show build metadata in settings",
      "isDirty": true,
    ]
    let data = try PropertyListSerialization.data(
      fromPropertyList: values,
      format: .xml,
      options: 0
    )

    let metadata = try XCTUnwrap(BuildMetadata.decode(data))

    XCTAssertEqual(metadata.shortSHA, "01234567")
    XCTAssertEqual(metadata.branch, "main")
    XCTAssertEqual(metadata.commitSubject, "Show build metadata in settings")
    XCTAssertEqual(metadata.commitDescription, "01234567 + local changes")
    XCTAssertTrue(metadata.isDirty)
  }

  func testUnauthorizedResponseNotifiesAuthenticatedClient() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [UnauthorizedURLProtocol.self]
    let urlSession = URLSession(configuration: configuration)
    let counter = AsyncCallCounter()
    let client = PodibleClient(
      rpcURL: try XCTUnwrap(URL(string: "https://podible.example.com/rpc")),
      accessToken: "expired-token",
      session: urlSession,
      unauthorizedHandler: {
        await counter.increment()
      }
    )

    do {
      _ = try await client.fetchLibraryItems()
      XCTFail("Expected the request to be unauthorized")
    } catch PodibleError.unauthorized {
      // Expected.
    } catch {
      XCTFail("Expected PodibleError.unauthorized, got \(error)")
    }

    let callCount = await counter.value
    XCTAssertEqual(callCount, 1)
  }

  func testUnauthorizedSessionIsClearedAndRequestsReauthentication() throws {
    let rpcURL = try XCTUnwrap(URL(string: "https://podible.example.com/rpc"))
    let controller = PodibleAuthController(
      session: podibleSession(rpcURL: rpcURL, accessToken: "expired-token")
    )

    controller.handleUnauthorized(rpcURL: rpcURL, accessToken: "expired-token")

    XCTAssertFalse(controller.isAuthenticated)
    XCTAssertTrue(controller.requiresReauthentication)
    XCTAssertEqual(
      controller.errorMessage,
      "Your Podible session expired. Sign in again to continue."
    )
  }

  func testUnauthorizedResponseFromStaleClientDoesNotClearNewSession() throws {
    let rpcURL = try XCTUnwrap(URL(string: "https://podible.example.com/rpc"))
    let controller = PodibleAuthController(
      session: podibleSession(rpcURL: rpcURL, accessToken: "new-token")
    )

    controller.handleUnauthorized(rpcURL: rpcURL, accessToken: "old-token")

    XCTAssertEqual(controller.accessToken, "new-token")
    XCTAssertFalse(controller.requiresReauthentication)
  }

  func testArtworkPaletteSamplerReadsDominantColor() throws {
    let image = try solidImage(red: 204, green: 34, blue: 17)
    let palette = try XCTUnwrap(ArtworkPaletteSampler.palette(from: image))

    XCTAssertEqual(palette.red, 0.80, accuracy: 0.02)
    XCTAssertEqual(palette.green, 0.13, accuracy: 0.02)
    XCTAssertEqual(palette.blue, 0.07, accuracy: 0.02)
  }

  private func podibleSession(rpcURL: URL, accessToken: String) -> PodibleAppSession {
    PodibleAppSession(
      rpcURLKey: PodibleClient.sessionKey(for: rpcURL),
      accessToken: accessToken,
      expiresAt: nil,
      expiresIn: nil,
      user: PodibleAuthUser(
        id: 1,
        displayName: "Test User",
        email: nil,
        name: nil,
        username: nil,
        plexUsername: nil,
        provider: nil,
        thumbUrl: nil,
        isAdmin: nil
      )
    )
  }

  func testArtworkPaletteSamplerFallsBackToNeutralArtAverage() throws {
    let image = try solidImage(red: 180, green: 180, blue: 180)
    let palette = try XCTUnwrap(ArtworkPaletteSampler.palette(from: image))

    XCTAssertEqual(palette.red, 0.71, accuracy: 0.02)
    XCTAssertEqual(palette.green, 0.71, accuracy: 0.02)
    XCTAssertEqual(palette.blue, 0.71, accuracy: 0.02)
  }

  func testArtworkPaletteCacheRoundTripsAndPrunesStoredPalettes() throws {
    let suiteName = "KindlingTests.ArtworkPaletteCache.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let cache = ArtworkPaletteCache(defaults: defaults)
    let retainedKey = "https://example.com/retained.jpg?v=1"
    let removedKey = "https://example.com/removed.jpg?v=1"
    let retainedPalette = ArtworkPalette(red: 0.12, green: 0.34, blue: 0.56)

    cache.store(retainedPalette, for: retainedKey)
    cache.store(ArtworkPalette(red: 0.8, green: 0.7, blue: 0.6), for: removedKey)

    XCTAssertEqual(cache.palette(for: retainedKey), retainedPalette)
    cache.removePalettes(excluding: [retainedKey])
    XCTAssertEqual(cache.palette(for: retainedKey), retainedPalette)
    XCTAssertNil(cache.palette(for: removedKey))
  }

  func testLibrarySyncCancellationDoesNotProduceUserFacingError() {
    XCTAssertNil(librarySyncErrorMessage(for: CancellationError()))
    XCTAssertNil(librarySyncErrorMessage(for: URLError(.cancelled)))
  }

  func testLibrarySyncFailureRemainsUserFacing() {
    let error = URLError(.notConnectedToInternet)

    XCTAssertEqual(librarySyncErrorMessage(for: error), error.localizedDescription)
  }

  func testStreamingRejectsFullResponseForNonzeroRangeRequest() {
    XCTAssertFalse(
      StreamingAssetLoader.canUseResponse(
        statusCode: 200,
        contentRange: nil,
        requestedOffset: 8_192
      )
    )
    XCTAssertTrue(
      StreamingAssetLoader.canUseResponse(
        statusCode: 200,
        contentRange: nil,
        requestedOffset: 0
      )
    )
  }

  func testStreamingRequiresPartialResponseToStartAtRequestedOffset() {
    XCTAssertTrue(
      StreamingAssetLoader.canUseResponse(
        statusCode: 206,
        contentRange: "bytes 8192-16383/100000",
        requestedOffset: 8_192
      )
    )
    XCTAssertFalse(
      StreamingAssetLoader.canUseResponse(
        statusCode: 206,
        contentRange: "bytes 0-8191/100000",
        requestedOffset: 8_192
      )
    )
    XCTAssertFalse(
      StreamingAssetLoader.canUseResponse(
        statusCode: 206,
        contentRange: nil,
        requestedOffset: 8_192
      )
    )
  }

  func testLibrarySessionRefreshFetchesRemoteLibraryOnce() async throws {
    let schema = Schema([
      Author.self,
      Series.self,
      LibraryBook.self,
      LibraryBookFile.self,
      LocalBookState.self,
      LibrarySyncState.self,
    ])
    let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: schema, configurations: [configuration])
    let client = PodibleMockClient(
      libraryItems: [
        PodibleLibraryItem(
          id: "book-1",
          title: "Wool",
          author: "Hugh Howey",
          status: .downloaded
        )
      ]
    )
    let viewModel = PodibleLibraryViewModel()

    await viewModel.refresh(using: client, modelContext: container.mainContext)

    let fetchCount = await client.fetchLibraryItemsCallCount()
    XCTAssertEqual(fetchCount, 1)
    XCTAssertEqual(viewModel.libraryItems.map(\.id), ["book-1"])
  }

  func testIdenticalDownloadPollDoesNotMutateLibraryState() {
    let item = PodibleLibraryItem(
      id: "book-1",
      title: "Wool",
      author: "Hugh Howey",
      status: .snatched,
      fullPseudoProgress: 42
    )
    let viewModel = PodibleLibraryViewModel()
    viewModel.libraryItems = [item]

    XCTAssertFalse(viewModel.mergeInProgressItem(item, forBookID: item.id))
    XCTAssertTrue(viewModel.downloadProgressByBookID.isEmpty)

    let updated = PodibleLibraryItem(
      id: item.id,
      title: item.title,
      author: item.author,
      status: item.status,
      fullPseudoProgress: 43
    )
    XCTAssertTrue(viewModel.mergeInProgressItem(updated, forBookID: item.id))
    XCTAssertEqual(viewModel.downloadProgressByBookID[item.id]?.ebook, 43)
  }

  func testMiniPlayerUsesCurrentChapterAndRemainingTime() {
    let chapters = [
      AudioPlayerController.Chapter(id: 0, title: "Chapter 2", startTime: 0, duration: 600),
      AudioPlayerController.Chapter(
        id: 1,
        title: "Chapter 3",
        startTime: 600,
        duration: 1_200
      ),
    ]

    XCTAssertEqual(
      miniPlayerViewData(
        bookTitle: "Wool",
        author: "Hugh Howey",
        isPlaying: true,
        chapters: chapters,
        currentTime: 1_200,
        totalDuration: 1_800
      ),
      MiniPlayerViewData(
        primaryText: "Chapter 3  •  10 mins left",
        secondaryText: "Wool  •  Hugh Howey",
        isPlaying: true
      )
    )
  }

  func testPlaybackRemainingTextUsesFriendlyMinutes() {
    XCTAssertEqual(playbackRemainingText(12 * 60 + 25), "12 mins left")
    XCTAssertEqual(playbackRemainingText(12 * 60), "12 mins left")
    XCTAssertEqual(playbackRemainingText(60), "1 min left")
    XCTAssertEqual(playbackRemainingText(25), "<1 min left")
  }

  func testResumeEstimateUsesTheSpeedOfTheSelectedBook() throws {
    let defaults = try isolatedDefaults(named: "ResumeRate")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    let container = try playbackTestContainer()
    let repository = PlaybackRepository(context: container.mainContext, defaults: defaults)
    let saved = PlaybackIdentity(canonicalID: "saved")
    repository.setPlaybackRate(1.5, identity: saved)
    repository.setPlaybackRate(1, identity: PlaybackIdentity(canonicalID: "other"))
    let player = AudioPlayerController(defaults: defaults, repository: repository)

    XCTAssertEqual(player.playbackRate, 1)
    XCTAssertEqual(player.resumeRate(for: saved), 1.5)
    XCTAssertEqual(
      playbackBookRemainingText(time: 900, duration: 6300, rate: player.resumeRate(for: saved)),
      "1 hr left in book at 1.5×")
  }

  func testPlaybackRatePersistsAcrossPlayerInstances() throws {
    let suiteName = "KindlingTests.PlaybackRate.\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let player = AudioPlayerController(defaults: defaults)
    player.setPlaybackRate(1.5)

    let restoredPlayer = AudioPlayerController(defaults: defaults)
    XCTAssertEqual(restoredPlayer.playbackRate, 1.5)
  }

  func testTranscriptStatusDecodesGenerationState() throws {
    let status = try JSONDecoder().decode(
      PodibleTranscriptStatus.self,
      from: Data(#"{"status":"running","error":null}"#.utf8)
    )

    XCTAssertEqual(status, PodibleTranscriptStatus(status: .running, error: nil))
  }

  func testPlaybackIdentityRetainsTranscriptRequestTarget() {
    let identity = PlaybackIdentity(
      openLibraryWorkID: "OL123W",
      podibleID: "42",
      manifestationID: 7
    )

    XCTAssertEqual(identity.podibleID, "42")
    XCTAssertEqual(identity.manifestationID, 7)
  }

  func testMiniPlayerFallsBackToBookMetadataWithoutChapters() {
    XCTAssertEqual(
      miniPlayerViewData(
        bookTitle: "Wool",
        author: "Hugh Howey",
        isPlaying: false,
        chapters: [],
        currentTime: 300,
        totalDuration: 1_800
      ),
      MiniPlayerViewData(
        primaryText: "Wool",
        secondaryText: "Hugh Howey",
        isPlaying: false
      )
    )
  }

  func testLibraryItemDecodesSeriesMembership() throws {
    let data = try XCTUnwrap(
      """
      {
        "id": "42",
        "bookname": "The Second Book",
        "authorname": "An Author",
        "description": "A plain description.",
        "descriptionHtml": "<p>A <strong>rich</strong> description.</p>",
        "status": "have",
        "series": [
          { "key": "OL123L", "name": "The Series", "position": "2" }
        ]
      }
      """.data(using: .utf8)
    )

    let item = try JSONDecoder().decode(PodibleLibraryItem.self, from: data)

    XCTAssertEqual(
      item.series, [PodibleBookSeriesMembership(key: "OL123L", name: "The Series", position: "2")])
    XCTAssertEqual(item.seriesKey, "OL123L")
    XCTAssertEqual(item.seriesTitle, "The Series")
    XCTAssertEqual(item.seriesPosition, 2)
    XCTAssertEqual(item.descriptionHTML, "<p>A <strong>rich</strong> description.</p>")
  }

  func testLibraryItemDecodesRequesterMetadata() throws {
    let data = try XCTUnwrap(
      """
      {
        "id": "42",
        "bookname": "Requested Book",
        "authorname": "An Author",
        "status": "have",
        "addedByUser": {
          "id": 7,
          "username": "reader",
          "displayName": "A Reader",
          "thumbUrl": "/avatars/reader.jpg"
        }
      }
      """.data(using: .utf8)
    )

    let item = try JSONDecoder().decode(PodibleLibraryItem.self, from: data)

    XCTAssertEqual(item.addedByUser?.id, 7)
    XCTAssertEqual(item.addedByUser?.preferredName, "A Reader")
    XCTAssertEqual(item.addedByUser?.thumbUrl, "/avatars/reader.jpg")
  }

  func testSeriesMembershipMatchesTheActiveSeriesInsteadOfTheFirstMembership() {
    let memberships = [
      PodibleBookSeriesMembership(key: "OL-OTHER", name: "Other Series", position: "8"),
      PodibleBookSeriesMembership(key: "OL-DCC", name: "Dungeon Crawler Carl", position: "3"),
    ]

    XCTAssertEqual(
      podibleSeriesMembership(
        matchingSeriesKey: "OL-DCC",
        seriesTitle: "Dungeon Crawler Carl",
        in: memberships
      ),
      memberships[1]
    )
  }

  func testSeriesMembershipFallsBackToCaseInsensitiveTitleMatch() {
    let membership = PodibleBookSeriesMembership(
      key: nil,
      name: "Dungeon Crawler Carl",
      position: "4"
    )

    XCTAssertEqual(
      podibleSeriesMembership(
        matchingSeriesKey: nil,
        seriesTitle: "dungeon crawler carl",
        in: [membership]
      ),
      membership
    )
  }

  @MainActor
  func testMarkdownDescriptionRendererPreservesFormatting() throws {
    let rendered = try XCTUnwrap(
      markdownDescriptionAttributedString(
        markdown: "A **rich** description.\n\nSecond paragraph with [a link](https://example.com)."
      )
    )

    let text = String(rendered.characters)
    XCTAssertTrue(text.contains("A rich description."))
    XCTAssertTrue(text.contains("Second paragraph with a link."))
    XCTAssertTrue(
      rendered.runs.contains {
        $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true
      }
    )
    XCTAssertTrue(rendered.runs.contains { $0.link == URL(string: "https://example.com") })
  }

  @MainActor
  func testMarkdownDescriptionRendererPreservesParagraphSeparators() throws {
    let rendered = try XCTUnwrap(
      markdownDescriptionAttributedString(
        markdown:
          "**New Achievement! Total, Utter Failure.**\r\n\r\nYou failed a quest.\r\n\r\nA floating fortress."
      )
    )

    XCTAssertEqual(
      String(rendered.characters),
      "New Achievement! Total, Utter Failure.\n\nYou failed a quest.\n\nA floating fortress."
    )
  }

  func testMarkdownDescriptionNormalizationRemovesCarriageReturnsAndLineBackslashes() {
    let description =
      "First sentence.\\\r\nSecond sentence.\\\r\n\\\r\nSecond paragraph.\\\r\n"

    XCTAssertEqual(
      normalizedMarkdownDescription(description),
      "First sentence. Second sentence.\n\nSecond paragraph."
    )
  }

  @MainActor
  func testLibraryBookPersistsRemotePresentationMetadata() throws {
    let schema = Schema([
      Author.self,
      Series.self,
      LibraryBook.self,
      LibraryBookFile.self,
      LocalBookState.self,
      LibrarySyncState.self,
    ])
    let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
    let container = try ModelContainer(for: schema, configurations: [configuration])
    let context = container.mainContext
    let seriesMemberships = [
      PodibleBookSeriesMembership(key: "OL123L", name: "The Series", position: "2"),
      PodibleBookSeriesMembership(key: "OL456L", name: "The Crossover", position: "1"),
    ]
    context.insert(
      LibraryBook(
        podibleId: "42",
        title: "The Second Book",
        descriptionHTML: "<p>A <strong>rich</strong> description.</p>",
        fullPseudoProgress: 63,
        seriesMembershipsJSON: podibleSeriesMembershipsData(seriesMemberships)
      )
    )
    try context.save()

    let persisted = try XCTUnwrap(context.fetch(FetchDescriptor<LibraryBook>()).first)
    XCTAssertEqual(
      persisted.descriptionHTML,
      "<p>A <strong>rich</strong> description.</p>"
    )
    XCTAssertEqual(persisted.fullPseudoProgress, 63)
    XCTAssertEqual(
      podibleSeriesMemberships(from: persisted.seriesMembershipsJSON),
      seriesMemberships
    )
  }

  func testLibraryBookPersistenceMapperKeepsPlaybackWhenRefreshOmitsIt() throws {
    let originalPlayback = PodiblePlayback(
      audio: PodiblePlaybackAudio(
        manifestationId: 42,
        label: "Audio",
        editionNote: nil,
        streamUrl: "/audio/42",
        chaptersUrl: "/chapters/42",
        transcriptUrl: nil,
        mimeType: "audio/mpeg",
        durationMs: 3_600_000,
        sizeBytes: 1_000
      ),
      ebook: nil
    )
    let originalPlaybackData = try JSONEncoder().encode(originalPlayback)
    let originalAuthor = Author(podibleId: "old", name: "Old Author")
    let updatedAuthor = Author(podibleId: "new", name: "New Author")
    let book = LibraryBook(
      podibleId: "book-1",
      title: "Old Title",
      playbackJSON: originalPlaybackData,
      author: originalAuthor
    )
    let item = PodibleLibraryItem(
      id: "book-1",
      title: "New Title",
      author: "New Author",
      summary: "Updated summary",
      descriptionHTML: "<p>Updated summary</p>",
      status: .downloaded,
      runtimeSeconds: 3_600,
      playback: nil
    )

    XCTAssertTrue(
      LibraryBookPersistenceMapper.update(
        book,
        with: item,
        author: updatedAuthor,
        series: nil
      )
    )
    XCTAssertEqual(book.title, "New Title")
    XCTAssertEqual(book.summary, "Updated summary")
    XCTAssertEqual(book.descriptionHTML, "<p>Updated summary</p>")
    XCTAssertEqual(book.runtimeSeconds, 3_600)
    XCTAssertEqual(book.playbackJSON, originalPlaybackData)
    XCTAssertTrue(book.author === updatedAuthor)
  }

  func testLibrarySeriesResponseDecodesOpenLibraryBooks() throws {
    let data = try XCTUnwrap(
      """
      {
        "series": { "key": "OL123L", "name": "The Series", "position": null },
        "libraryBooks": [],
        "openLibraryBooks": [
          {
            "openLibraryKey": "/works/OL456W",
            "title": "The First Book",
            "author": "An Author",
            "publishedAt": "2024",
            "coverId": 123,
            "series": [
              { "key": "OL123L", "name": "The Series", "position": "1" }
            ]
          }
        ]
      }
      """.data(using: .utf8)
    )

    let response = try JSONDecoder().decode(PodibleLibrarySeriesRPCResult.self, from: data)

    XCTAssertEqual(response.series.name, "The Series")
    XCTAssertEqual(response.openLibraryBooks.map(\.openLibraryKey), ["/works/OL456W"])
    XCTAssertEqual(response.openLibraryBooks.first?.series.first?.numericPosition, 1)
  }

  func testLibraryAuthorResponseDecodesOwnedAndOpenLibraryBooks() throws {
    let data = try XCTUnwrap(
      """
      {
        "author": "Hugh Howey",
        "libraryBooks": [],
        "openLibraryBooks": [
          {
            "openLibraryKey": "/works/OL17377506W",
            "title": "Sand",
            "author": "Hugh Howey",
            "publishedAt": "2014-01-01T00:00:00.000Z",
            "coverId": 456,
            "series": []
          }
        ]
      }
      """.data(using: .utf8)
    )

    let response = try JSONDecoder().decode(PodibleLibraryAuthorRPCResult.self, from: data)

    XCTAssertEqual(response.author, "Hugh Howey")
    XCTAssertEqual(response.openLibraryBooks.map(\.openLibraryKey), ["/works/OL17377506W"])
    XCTAssertEqual(response.openLibraryBooks.first?.author, "Hugh Howey")
  }

  func testBookSeriesRouteFormatsNumericAndFreeformPositions() {
    XCTAssertEqual(
      BookSeriesRoute(id: "one", title: "Series", seriesKey: "one", position: "2").displayText,
      "Series 2"
    )
    XCTAssertEqual(
      BookSeriesRoute(
        id: "two",
        title: "Series",
        seriesKey: "two",
        position: "Prequel"
      ).displayText,
      "Series Prequel"
    )
  }

  func testAuthorRouteUsesWorksByTitle() {
    let author = BookAuthorRoute(name: "Hugh Howey")

    XCTAssertEqual(author.title, "Works by Hugh Howey")
    XCTAssertEqual(BookGroupRoute.author(author).title, "Works by Hugh Howey")
  }

  func testRelatedBookIdentityNormalizesAuthorAndTitleForDeduplication() {
    XCTAssertEqual(
      relatedBookIdentity(title: "  The   Résumé  ", author: "AN AUTHOR"),
      relatedBookIdentity(title: "the resume", author: "an author")
    )
  }

  func testNewOnPodibleExcludesFavoriteAndReadBooks() {
    XCTAssertTrue(belongsInNewOnPodible(isFavorite: false, isRead: false))
    XCTAssertFalse(belongsInNewOnPodible(isFavorite: true, isRead: false))
    XCTAssertFalse(belongsInNewOnPodible(isFavorite: false, isRead: true))
    XCTAssertFalse(belongsInNewOnPodible(isFavorite: true, isRead: true))
  }

  func testContinueReadingUsesPersistedProgress() {
    XCTAssertTrue(belongsInContinueReading(progress: 0.25, isRead: false))
    XCTAssertFalse(belongsInContinueReading(progress: nil, isRead: false))
    XCTAssertFalse(belongsInContinueReading(progress: 0, isRead: false))
    XCTAssertFalse(belongsInContinueReading(progress: 0.25, isRead: true))
    XCTAssertFalse(belongsInContinueReading(progress: 1, isRead: false))
  }

  func testTBRExcludesBooksWithPersistedProgress() {
    XCTAssertTrue(belongsInTBR(isFavorite: true, isRead: false, progress: nil))
    XCTAssertTrue(belongsInTBR(isFavorite: true, isRead: false, progress: 0))
    XCTAssertFalse(belongsInTBR(isFavorite: true, isRead: false, progress: 0.25))
    XCTAssertFalse(belongsInTBR(isFavorite: true, isRead: true, progress: 0))
    XCTAssertFalse(belongsInTBR(isFavorite: false, isRead: false, progress: 0))
  }

  func testMarkingReadFavoritesBookWithoutChangingProgress() {
    let resumeKey = resumePositionKeyPrefix + "book"
    UserDefaults.standard.set(1_234.5, forKey: resumeKey)
    defer { UserDefaults.standard.removeObject(forKey: resumeKey) }
    let state = LocalBookState(
      bookPodibleId: "book",
      isFavorite: false,
      isRead: false,
      progressSeconds: 1_234.5
    )

    setReadState(true, on: state)

    XCTAssertEqual(state.isRead, true)
    XCTAssertEqual(state.isFavorite, true)
    XCTAssertEqual(state.progressSeconds, 1_234.5)
    XCTAssertEqual(UserDefaults.standard.double(forKey: resumeKey), 1_234.5)
  }

  func testMarkingUnreadKeepsBookFavoritedAndPreservesProgress() {
    let state = LocalBookState(
      bookPodibleId: "book",
      isFavorite: true,
      isRead: true,
      progressSeconds: 1_234.5
    )

    setReadState(false, on: state)

    XCTAssertEqual(state.isRead, false)
    XCTAssertEqual(state.isFavorite, true)
    XCTAssertEqual(state.progressSeconds, 1_234.5)
  }

  func testReadBookIsSavedEvenWithLegacyFavoriteState() {
    let state = LocalBookState(bookPodibleId: "book", isFavorite: false, isRead: true)

    XCTAssertTrue(isSavedBookState(state))
  }

  func testBookInProgressIsSavedWithoutExplicitFavoriteState() {
    let state = LocalBookState(bookPodibleId: "book", isFavorite: false, isRead: false)

    XCTAssertTrue(isSavedBookState(state, progress: 0.25))
    XCTAssertFalse(isSavedBookState(state, progress: 0))
    XCTAssertFalse(isSavedBookState(state, progress: nil))
  }

  @MainActor
  func testLibraryStoreReadMutationPreservesProgressAndMakesBookSaved() throws {
    let schema = Schema([
      Author.self,
      Series.self,
      LibraryBook.self,
      LibraryBookFile.self,
      LocalBookState.self,
      LibrarySyncState.self,
      BookActivityState.self,
    ])
    let container = try ModelContainer(
      for: schema,
      configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let book = LibraryBook(podibleId: "book", title: "Book")
    let state = LocalBookState(
      bookPodibleId: "book",
      isFavorite: false,
      isRead: false,
      progressSeconds: 321,
      book: book
    )
    book.localState = state
    container.mainContext.insert(book)
    container.mainContext.insert(state)
    let store = LibraryStore()
    store.update(books: [book], activities: [], syncStates: [])

    try store.toggleRead(
      bookID: book.podibleId,
      at: Date(timeIntervalSince1970: 123),
      context: container.mainContext
    )

    XCTAssertEqual(state.isRead, true)
    XCTAssertEqual(state.isFavorite, true)
    XCTAssertEqual(state.progressSeconds, 321)
    XCTAssertEqual(store.activity(for: book.podibleId)?.readAt, Date(timeIntervalSince1970: 123))
  }

  @MainActor
  func testLibraryStoreDoesNotToggleFavoriteForBookInProgress() throws {
    let schema = Schema([
      Author.self,
      Series.self,
      LibraryBook.self,
      LibraryBookFile.self,
      LocalBookState.self,
      LibrarySyncState.self,
      BookActivityState.self,
    ])
    let container = try ModelContainer(
      for: schema,
      configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
    )
    let book = LibraryBook(podibleId: "book", title: "Book")
    let state = LocalBookState(bookPodibleId: "book", isFavorite: true, book: book)
    book.localState = state
    container.mainContext.insert(book)
    container.mainContext.insert(state)
    let store = LibraryStore()
    store.update(books: [book], activities: [], syncStates: [])

    try store.toggleFavorite(bookID: book.podibleId, progress: 0.25, context: container.mainContext)

    XCTAssertEqual(state.isFavorite, true)
  }

  func testHomeCollectionsReadPlaybackProgressOncePerBook() {
    let inProgress = LibraryBook(podibleId: "progress", title: "In Progress")
    let tbr = LibraryBook(podibleId: "tbr", title: "TBR")
    tbr.localState = LocalBookState(bookPodibleId: tbr.podibleId, isFavorite: true, book: tbr)
    let unread = LibraryBook(podibleId: "new", title: "New")
    let store = LibraryStore()
    store.update(books: [inProgress, tbr, unread], activities: [], syncStates: [])
    var progressReads: [String: Int] = [:]

    let collections = store.homeCollections(
      progress: { book in
        progressReads[book.podibleId, default: 0] += 1
        return book.podibleId == inProgress.podibleId ? 0.25 : nil
      },
      lastPlayedAt: { _ in .now }
    )

    XCTAssertEqual(progressReads, ["progress": 1, "tbr": 1, "new": 1])
    XCTAssertEqual(collections[.continueReading]?.map(\.podibleId), ["progress"])
    XCTAssertEqual(collections[.tbr]?.map(\.podibleId), ["tbr"])
    XCTAssertEqual(collections[.newOnPodible]?.map(\.podibleId), ["new"])
  }

  func testLibraryCollectionsHaveStableTitles() {
    XCTAssertEqual(
      LibraryCollection.allCases.map(\.title),
      ["Continue Listening", "Want to Read", "New on Podible", "Recently Viewed", "Read"]
    )
  }

  func testArtworkPaletteRevisionIsStableAndTracksArtworkChanges() {
    let updatedAt = Date(timeIntervalSince1970: 1_234)
    let books = [(id: "book", coverURL: Optional("/cover.jpg"), updatedAt: Optional(updatedAt))]
    let revision = artworkPaletteRevision(
      baseURL: "https://podible.test",
      accessToken: "token",
      books: books
    )

    XCTAssertEqual(
      revision,
      artworkPaletteRevision(
        baseURL: "https://podible.test",
        accessToken: "token",
        books: books
      )
    )
    XCTAssertNotEqual(
      revision,
      artworkPaletteRevision(
        baseURL: "https://podible.test",
        accessToken: "token",
        books: [(id: "book", coverURL: "/new-cover.jpg", updatedAt: updatedAt)]
      )
    )
  }

  func testManifestationResumeIDMigratesLegacyPlaybackPosition() throws {
    let legacyResumeID = "OL123W"
    let manifestationResumeID = "\(legacyResumeID)#manifestation-456"
    let identity = PlaybackIdentity(canonicalID: manifestationResumeID)
    let expectedPosition = 3_218.5
    let defaults = try isolatedDefaults(named: "LegacyManifestationPosition")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    let legacyKey = resumePositionKeyPrefix + legacyResumeID
    let manifestationKey = resumePositionKeyPrefix + manifestationResumeID
    defaults.set(expectedPosition, forKey: legacyKey)
    defaults.set(0, forKey: manifestationKey)

    let player = AudioPlayerController(defaults: defaults)
    player.load(
      url: URL(fileURLWithPath: "/tmp/kindling-regression-audio.m4b"),
      identity: identity,
      title: "Regression Test"
    )

    XCTAssertEqual(player.progress.currentTime, expectedPosition, accuracy: 0.001)
    XCTAssertEqual(defaults.double(forKey: manifestationKey), expectedPosition, accuracy: 0.001)
    XCTAssertNil(defaults.object(forKey: legacyKey))
  }

  func testActualEndOfAudioPersistsCompletionAndEmitsOneFinishEvent() async throws {
    let defaults = try isolatedDefaults(named: "ActualAudioCompletion")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    let container = try playbackTestContainer()
    let repository = PlaybackRepository(context: container.mainContext, defaults: defaults)
    let identity = PlaybackIdentity(canonicalID: "short-audiobook")
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("kindling-completion-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
    let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 800))
    buffer.frameLength = 800
    if let samples = buffer.floatChannelData {
      samples[0].initialize(repeating: 0, count: 800)
    }
    do {
      let file = try AVAudioFile(forWriting: url, settings: format.settings)
      try file.write(from: buffer)
    }
    let player = AudioPlayerController(defaults: defaults, repository: repository)
    let finished = expectation(forNotification: .audioPlayerDidFinishItem, object: player)
    player.load(url: url, identity: identity, title: "Short Audiobook")
    player.play()
    await fulfillment(of: [finished], timeout: 10)
    XCTAssertTrue(player.hasFinished)
    XCTAssertFalse(player.isPlaying)
    XCTAssertEqual(player.currentTime, player.duration, accuracy: 0.001)
    XCTAssertNotNil(repository.completedDuration(for: identity))
    player.play()
    XCTAssertFalse(player.isPlaying)
    player.unload()
    XCTAssertNotNil(repository.completedDuration(for: identity))
  }

  func testFinishedBookStaysAtEndAndIgnoresPlayUntilSeekingBack() throws {
    let defaults = try isolatedDefaults(named: "FinishedPlayback")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    let identity = PlaybackIdentity(canonicalID: "finished-book")
    let player = AudioPlayerController(defaults: defaults)
    player.load(
      url: URL(fileURLWithPath: "/tmp/kindling-finished-regression.m4b"),
      identity: identity, title: "Finished Book"
    )
    player.progress.duration = 120
    player.progress.currentTime = 119
    player.finishPlayback()
    player.play()
    player.stop()

    XCTAssertTrue(player.hasFinished)
    XCTAssertFalse(player.isPlaying)
    XCTAssertEqual(player.currentTime, 120)
    XCTAssertEqual(defaults.double(forKey: resumePositionKeyPrefix + identity.canonicalID), 120)

    let restored = AudioPlayerController(defaults: defaults)
    restored.play()  // A queued system play must not restart a completed session.
    restored.load(
      url: URL(fileURLWithPath: "/tmp/kindling-finished-regression.m4b"),
      identity: identity, title: "Finished Book"
    )
    XCTAssertTrue(restored.hasFinished)
    XCTAssertFalse(restored.isPlaying)
    XCTAssertEqual(restored.currentTime, 120)
    restored.seek(to: 60)
    XCTAssertFalse(restored.hasFinished)
    XCTAssertEqual(restored.currentTime, 60)
  }

  func testFinishedPlaybackSurvivesRepositoryRecovery() throws {
    let defaults = try isolatedDefaults(named: "FinishedRecovery")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    let container = try playbackTestContainer()
    let identity = PlaybackIdentity(canonicalID: "finished-book")
    let repository = PlaybackRepository(context: container.mainContext, defaults: defaults)
    repository.checkpoint(
      identity: identity, position: 120, duration: 120, playbackRate: 1, flush: false)
    let restored = PlaybackRepository(context: container.mainContext, defaults: defaults)
    restored.flushRecoveryJournal()
    XCTAssertEqual(restored.completedDuration(for: identity), 120)
    XCTAssertEqual(restored.position(for: identity), 120)
    restored.checkpoint(
      identity: identity, position: 60, duration: 120, playbackRate: 1, flush: true)
    XCTAssertNil(restored.completedDuration(for: identity))
  }

  func testSystemPlayBeforeSessionRestoreDefersPlaybackAtSavedPosition() throws {
    let defaults = try isolatedDefaults(named: "SystemPlayResume")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    let identity = PlaybackIdentity(canonicalID: "suggested-audio-book")
    let savedPosition = 1_234.5
    defaults.set(savedPosition, forKey: resumePositionKeyPrefix + identity.canonicalID)
    let player = AudioPlayerController(defaults: defaults)

    player.play()

    XCTAssertFalse(player.isPlaying)

    player.load(
      url: URL(fileURLWithPath: "/tmp/kindling-system-play-regression.m4b"),
      identity: identity,
      title: "Suggested Audio Book"
    )

    XCTAssertNotNil(defaults.data(forKey: "audioPlayer.lastSession"))
    XCTAssertEqual(
      player.progress.currentTime,
      savedPosition - 2.5,
      accuracy: 0.001
    )
  }

  func testSessionRestoreDoesNotReplaceAnAlreadyLoadedBook() throws {
    let defaults = try isolatedDefaults(named: "ActiveSessionRestore")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    let activeIdentity = PlaybackIdentity(canonicalID: "active-book")
    let player = AudioPlayerController(defaults: defaults)
    player.loadStreaming(
      httpURL: URL(string: "https://example.com/active.mp3")!,
      accessToken: "token",
      identity: activeIdentity,
      title: "Active Book"
    )
    player.seek(to: 456)
    defaults.set(
      try JSONSerialization.data(withJSONObject: [
        "resumeID": "stale-book",
        "streamingURLString": "https://example.com/stale.mp3",
        "title": "Stale Book",
        "author": "",
        "description": "",
      ]),
      forKey: "audioPlayer.lastSession"
    )

    XCTAssertFalse(player.restoreLastSession(accessToken: "token"))
    XCTAssertEqual(player.activePlaybackIdentity, activeIdentity)
    XCTAssertEqual(player.title, "Active Book")
    XCTAssertEqual(player.progress.currentTime, 456, accuracy: 0.001)
  }

  func testLegacySessionRestoresWithCanonicalPodibleIdentityAndPosition() throws {
    let defaults = try isolatedDefaults(named: "CanonicalSessionRestore")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    let container = try playbackTestContainer()
    container.mainContext.insert(
      PlaybackState(
        canonicalID: "OL123W#manifestation-7",
        positionSeconds: 654,
        updatedAt: Date(timeIntervalSince1970: 1)
      )
    )
    try container.mainContext.save()
    defaults.set(
      try JSONSerialization.data(withJSONObject: [
        "resumeID": "OL123W#manifestation-7",
        "podibleID": "podible-123",
        "manifestationID": 7,
        "streamingURLString": "https://example.com/audio.mp3",
        "title": "Restored Book",
        "author": "Author",
        "description": "",
      ]),
      forKey: "audioPlayer.lastSession"
    )
    let repository = PlaybackRepository(context: container.mainContext, defaults: defaults)
    let player = AudioPlayerController(defaults: defaults, repository: repository)

    XCTAssertTrue(player.restoreLastSession(accessToken: "token"))
    XCTAssertEqual(player.activeResumeID, "podible-123#manifestation-7")
    XCTAssertEqual(player.progress.currentTime, 654, accuracy: 0.001)

    let states = try container.mainContext.fetch(FetchDescriptor<PlaybackState>())
    XCTAssertEqual(states.count, 1)
    XCTAssertEqual(states.first?.canonicalID, "podible-123#manifestation-7")
  }

  func testMissingLocalSessionDoesNotClearPlaybackPosition() throws {
    let defaults = try isolatedDefaults(named: "MissingLocalSession")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    let container = try playbackTestContainer()
    let repository = PlaybackRepository(context: container.mainContext, defaults: defaults)
    let identity = PlaybackIdentity(canonicalID: "missing-local-book")
    repository.checkpoint(
      identity: identity,
      position: 789,
      duration: 1_000,
      playbackRate: 1,
      flush: true
    )
    defaults.set(789, forKey: resumePositionKeyPrefix + identity.canonicalID)
    defaults.set(
      try JSONSerialization.data(withJSONObject: [
        "resumeID": identity.canonicalID,
        "fileRelativePath": "missing-\(UUID().uuidString).m4b",
        "title": "Missing Local Book",
        "author": "",
        "description": "",
      ]),
      forKey: "audioPlayer.lastSession"
    )
    let player = AudioPlayerController(defaults: defaults, repository: repository)

    XCTAssertFalse(player.restoreLastSession())
    XCTAssertEqual(repository.position(for: identity), 789)
    XCTAssertEqual(
      defaults.double(forKey: resumePositionKeyPrefix + identity.canonicalID),
      789
    )
  }

  #if os(iOS)
    func testAudioInterruptionPauseCheckpointsCurrentPosition() throws {
      let defaults = try isolatedDefaults(named: "InterruptionCheckpoint")
      defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
      let identity = PlaybackIdentity(canonicalID: "interrupted-book")
      let player = AudioPlayerController(defaults: defaults)
      player.loadStreaming(
        httpURL: URL(string: "https://example.com/interrupted.mp3")!,
        accessToken: "token",
        identity: identity,
        title: "Interrupted Book"
      )
      player.play()
      player.progress.currentTime = 654

      NotificationCenter.default.post(
        name: AVAudioSession.interruptionNotification,
        object: AVAudioSession.sharedInstance(),
        userInfo: [
          AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue
        ]
      )

      XCTAssertFalse(player.isPlaying)
      XCTAssertEqual(
        defaults.double(forKey: resumePositionKeyPrefix + identity.canonicalID),
        654
      )
    }
  #endif

  func testLoadMigratesOpenLibraryPositionToCanonicalPodibleIdentity() throws {
    let openLibraryResumeID = "OL123W#manifestation-456"
    let openLibraryLegacyResumeID = "OL123W"
    let podibleResumeID = "podible-123#manifestation-456"
    let identity = PlaybackIdentity(
      openLibraryWorkID: openLibraryLegacyResumeID,
      podibleID: "podible-123",
      manifestationID: 456
    )
    let expectedPosition = 3_218.5
    let defaults = try isolatedDefaults(named: "OpenLibraryIdentityMigration")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    let openLibraryKey = resumePositionKeyPrefix + openLibraryResumeID
    let openLibraryLegacyKey = resumePositionKeyPrefix + openLibraryLegacyResumeID
    let podibleKey = resumePositionKeyPrefix + podibleResumeID
    defaults.set(expectedPosition, forKey: openLibraryKey)
    defaults.set(0, forKey: podibleKey)

    let player = AudioPlayerController(defaults: defaults)
    player.load(
      url: URL(fileURLWithPath: "/tmp/kindling-regression-audio.m4b"),
      identity: identity,
      title: "Regression Test"
    )

    XCTAssertEqual(player.progress.currentTime, expectedPosition, accuracy: 0.001)
    XCTAssertEqual(defaults.double(forKey: podibleKey), expectedPosition, accuracy: 0.001)
    XCTAssertNil(defaults.object(forKey: openLibraryKey))
    XCTAssertNil(defaults.object(forKey: openLibraryLegacyKey))
  }

  func testPersistedProgressLookupDoesNotRewriteResumeAliases() throws {
    let identity = PlaybackIdentity(
      openLibraryWorkID: "OL123W",
      podibleID: "podible-123",
      manifestationID: 456
    )
    let expectedPosition = 1_234.5
    let defaults = try isolatedDefaults(named: "ReadOnlyLegacyProgress")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    defaults.set(expectedPosition, forKey: resumePositionKeyPrefix + "OL123W")

    let player = AudioPlayerController(defaults: defaults)
    let progress = try XCTUnwrap(
      player.persistedProgress(identity: identity, duration: 2_469)
    )

    XCTAssertEqual(progress, 0.5, accuracy: 0.001)
    XCTAssertNil(defaults.object(forKey: resumePositionKeyPrefix + identity.canonicalID))
    XCTAssertNil(defaults.object(forKey: resumePositionKeyPrefix + "podible-123"))
    XCTAssertNil(
      defaults.object(forKey: resumePositionKeyPrefix + "podible-123#manifestation-456")
    )
  }

  func testPlaybackIdentityUsesCanonicalPodibleManifestationKey() {
    let identity = PlaybackIdentity(
      openLibraryWorkID: "OL123W",
      podibleID: "podible-123",
      manifestationID: 456
    )

    XCTAssertEqual(identity.canonicalID, "podible-123#manifestation-456")
    XCTAssertEqual(identity.allResumeIDs, ["podible-123#manifestation-456"])
    XCTAssertEqual(
      identity.migrationResumeIDs,
      [
        "podible-123#manifestation-456",
        "OL123W#manifestation-456",
        "podible-123",
        "OL123W",
      ]
    )
    XCTAssertTrue(identity.matches("podible-123#manifestation-456"))
    XCTAssertFalse(identity.matches("OL123W#manifestation-456"))
    XCTAssertFalse(identity.matches("podible-123"))
    XCTAssertFalse(identity.matches("other-book"))
  }

  @MainActor
  func testV1StoreMigratesToPlaybackStateSchemaWithoutLosingLibraryState() throws {
    let storeURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("KindlingMigration-\(UUID().uuidString).sqlite")
    defer {
      for suffix in ["", "-shm", "-wal"] {
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: storeURL.path + suffix))
      }
    }

    do {
      let configuration = ModelConfiguration(
        "migration-test",
        schema: Schema(versionedSchema: KindlingSchemaV1.self),
        url: storeURL
      )
      let container = try ModelContainer(
        for: Schema(versionedSchema: KindlingSchemaV1.self),
        configurations: [configuration]
      )
      let book = LibraryBook(podibleId: "book", title: "Preserved Book")
      let state = LocalBookState(
        bookPodibleId: "book",
        isFavorite: true,
        progressSeconds: 987.5,
        book: book
      )
      container.mainContext.insert(book)
      container.mainContext.insert(state)
      try container.mainContext.save()
    }

    let configuration = ModelConfiguration(
      "migration-test",
      schema: Schema(versionedSchema: KindlingSchemaV2.self),
      url: storeURL
    )
    let container = try ModelContainer(
      for: Schema(versionedSchema: KindlingSchemaV2.self),
      migrationPlan: KindlingMigrationPlan.self,
      configurations: [configuration]
    )

    let book = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<LibraryBook>()).first)
    XCTAssertEqual(book.title, "Preserved Book")
    XCTAssertEqual(book.localState?.isFavorite, true)
    XCTAssertEqual(book.localState?.progressSeconds, 987.5)
    XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<PlaybackState>()).isEmpty)
  }

  @MainActor
  func testV2StoreMigratesToBookActivitySchemaWithoutLosingPlayback() throws {
    let storeURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("KindlingActivityMigration-\(UUID().uuidString).sqlite")
    defer {
      for suffix in ["", "-shm", "-wal"] {
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: storeURL.path + suffix))
      }
    }
    do {
      let configuration = ModelConfiguration(
        "activity-migration-test",
        schema: Schema(versionedSchema: KindlingSchemaV2.self),
        url: storeURL
      )
      let container = try ModelContainer(
        for: Schema(versionedSchema: KindlingSchemaV2.self),
        migrationPlan: KindlingMigrationPlan.self,
        configurations: [configuration]
      )
      container.mainContext.insert(
        PlaybackState(canonicalID: "book", positionSeconds: 456, playbackRate: 1.5)
      )
      try container.mainContext.save()
    }

    let configuration = ModelConfiguration(
      "activity-migration-test",
      schema: Schema(versionedSchema: KindlingSchemaV3.self),
      url: storeURL
    )
    let container = try ModelContainer(
      for: Schema(versionedSchema: KindlingSchemaV3.self),
      migrationPlan: KindlingMigrationPlan.self,
      configurations: [configuration]
    )
    let playback = try XCTUnwrap(
      container.mainContext.fetch(FetchDescriptor<PlaybackState>()).first)
    XCTAssertEqual(playback.positionSeconds, 456)
    XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<BookActivityState>()).isEmpty)
  }

  @MainActor
  func testV3StoreMigratesToAttributionSchemaWithoutLosingLibraryData() throws {
    let storeURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("KindlingAttributionMigration-\(UUID().uuidString).sqlite")
    defer {
      for suffix in ["", "-shm", "-wal"] {
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: storeURL.path + suffix))
      }
    }

    do {
      let configuration = ModelConfiguration(
        "attribution-migration-test",
        schema: Schema(versionedSchema: KindlingSchemaV3.self),
        url: storeURL
      )
      let container = try ModelContainer(
        for: Schema(versionedSchema: KindlingSchemaV3.self),
        migrationPlan: KindlingMigrationPlan.self,
        configurations: [configuration]
      )
      container.mainContext.insert(LibraryBook(podibleId: "42", title: "Preserved Book"))
      try container.mainContext.save()
    }

    let configuration = ModelConfiguration(
      "attribution-migration-test",
      schema: Schema(versionedSchema: KindlingSchemaV4.self),
      url: storeURL
    )
    let container = try ModelContainer(
      for: Schema(versionedSchema: KindlingSchemaV4.self),
      migrationPlan: KindlingMigrationPlan.self,
      configurations: [configuration]
    )

    let book = try XCTUnwrap(container.mainContext.fetch(FetchDescriptor<LibraryBook>()).first)
    XCTAssertEqual(book.title, "Preserved Book")
    XCTAssertTrue(try container.mainContext.fetch(FetchDescriptor<BookAttribution>()).isEmpty)
  }

  @MainActor
  func testPlaybackRepositoryImportsLegacyPositionIdempotently() throws {
    let defaults = try isolatedDefaults(named: "LegacyImport")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    defaults.set(432.1, forKey: resumePositionKeyPrefix + "book#manifestation-7")
    defaults.set(1.5, forKey: "audioPlayer.playbackRate")
    let container = try playbackTestContainer()
    let repository = PlaybackRepository(context: container.mainContext, defaults: defaults)

    try repository.migrateLegacyState()
    try repository.migrateLegacyState()

    let states = try container.mainContext.fetch(FetchDescriptor<PlaybackState>())
    XCTAssertEqual(states.count, 1)
    XCTAssertEqual(states.first?.positionSeconds, 432.1)
    XCTAssertEqual(states.first?.playbackRate, 1.5)
    XCTAssertNil(defaults.object(forKey: resumePositionKeyPrefix + "book#manifestation-7"))
  }

  @MainActor
  func testStartupMigrationCanonicalizesKnownBookPlaybackIdentity() throws {
    let defaults = try isolatedDefaults(named: "StartupIdentityMigration")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    defaults.set(432.1, forKey: resumePositionKeyPrefix + "OL123W#manifestation-7")
    defaults.set(765.4, forKey: resumePositionKeyPrefix + "OL123W#manifestation-8")
    let container = try playbackTestContainer()
    let alternateAudio = PodiblePlaybackAudio(
      manifestationId: 8,
      label: "Alternate",
      editionNote: nil,
      streamUrl: "https://example.com/alternate-audio",
      chaptersUrl: "https://example.com/alternate-chapters",
      transcriptUrl: nil,
      mimeType: "audio/mpeg",
      durationMs: 2_000,
      sizeBytes: 200
    )
    let playbackJSON = try JSONEncoder().encode(
      PodiblePlayback(
        audio: PodiblePlaybackAudio(
          manifestationId: 7,
          label: nil,
          editionNote: nil,
          streamUrl: "https://example.com/audio",
          chaptersUrl: "https://example.com/chapters",
          transcriptUrl: nil,
          mimeType: "audio/mpeg",
          durationMs: 1_000,
          sizeBytes: 100
        ),
        audioOptions: [alternateAudio],
        ebook: nil
      )
    )
    container.mainContext.insert(
      LibraryBook(
        podibleId: "podible-123",
        openLibraryWorkID: "OL123W",
        title: "Migrated Book",
        playbackJSON: playbackJSON
      )
    )
    try container.mainContext.save()
    let repository = PlaybackRepository(context: container.mainContext, defaults: defaults)

    try repository.migrateLegacyState()
    try repository.migrateLegacyState()

    let states = try container.mainContext.fetch(FetchDescriptor<PlaybackState>())
    XCTAssertEqual(states.count, 2)
    XCTAssertEqual(
      Dictionary(uniqueKeysWithValues: states.map { ($0.canonicalID, $0.positionSeconds) }),
      [
        "podible-123#manifestation-7": 432.1,
        "podible-123#manifestation-8": 765.4,
      ]
    )
    XCTAssertNil(
      defaults.object(forKey: resumePositionKeyPrefix + "OL123W#manifestation-7")
    )
    XCTAssertNil(
      defaults.object(forKey: resumePositionKeyPrefix + "OL123W#manifestation-8")
    )
  }

  @MainActor
  func testPlaybackRepositoryKeepsManifestationsIndependent() throws {
    let defaults = try isolatedDefaults(named: "Manifestations")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    let container = try playbackTestContainer()
    let repository = PlaybackRepository(context: container.mainContext, defaults: defaults)
    let first = PlaybackIdentity(canonicalID: "book#manifestation-1")
    let second = PlaybackIdentity(canonicalID: "book#manifestation-2")

    repository.checkpoint(
      identity: first, position: 100, duration: 1_000, playbackRate: 1, flush: true)
    repository.checkpoint(
      identity: second, position: 250, duration: 1_000, playbackRate: 1.25, flush: true)

    XCTAssertEqual(repository.position(for: first), 100)
    XCTAssertEqual(repository.position(for: second), 250)
  }

  @MainActor
  func testPlaybackRepositoryIndexesNewStateForRepeatedReads() throws {
    let defaults = try isolatedDefaults(named: "IndexedReads")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    let container = try playbackTestContainer()
    let repository = PlaybackRepository(context: container.mainContext, defaults: defaults)
    let identity = PlaybackIdentity(canonicalID: "indexed-book")

    repository.checkpoint(
      identity: identity,
      position: 321,
      duration: 1_000,
      playbackRate: 1,
      flush: true
    )

    for _ in 0..<100 {
      XCTAssertEqual(repository.position(for: identity), 321)
    }
    let states = try container.mainContext.fetch(FetchDescriptor<PlaybackState>())
    XCTAssertEqual(states.map(\.canonicalID), ["indexed-book"])
  }

  @MainActor
  func testPlaybackRepositoryMigratesLegacyRowToCanonicalIdentity() throws {
    let defaults = try isolatedDefaults(named: "CanonicalIdentityMigration")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    let container = try playbackTestContainer()
    let legacyState = PlaybackState(
      canonicalID: "OL123W#manifestation-7",
      aliasesJSON: try JSONEncoder().encode([
        "OL123W#manifestation-7", "OL123W", "podible-123", "podible-123#manifestation-7",
      ]),
      bookPodibleID: "podible-123",
      manifestationID: 7,
      positionSeconds: 321,
      playbackRate: 1.25,
      updatedAt: Date(timeIntervalSince1970: 100)
    )
    container.mainContext.insert(legacyState)
    try container.mainContext.save()
    let repository = PlaybackRepository(context: container.mainContext, defaults: defaults)
    let identity = PlaybackIdentity(
      openLibraryWorkID: "OL123W",
      podibleID: "podible-123",
      manifestationID: 7
    )

    XCTAssertEqual(repository.position(for: identity), 321)

    let states = try container.mainContext.fetch(FetchDescriptor<PlaybackState>())
    XCTAssertEqual(states.count, 1)
    XCTAssertEqual(states.first?.canonicalID, "podible-123#manifestation-7")
    XCTAssertEqual(states.first?.positionSeconds, 321)
    XCTAssertEqual(states.first?.playbackRate, 1.25)
    XCTAssertNil(states.first?.aliasesJSON)
  }

  @MainActor
  func testBareLegacyPositionMigratesToOnlyOneManifestation() throws {
    let defaults = try isolatedDefaults(named: "SingleManifestationMigration")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    let container = try playbackTestContainer()
    container.mainContext.insert(
      PlaybackState(
        canonicalID: "podible-123",
        aliasesJSON: try JSONEncoder().encode(["podible-123"]),
        bookPodibleID: "podible-123",
        positionSeconds: 321,
        updatedAt: Date(timeIntervalSince1970: 1)
      )
    )
    try container.mainContext.save()
    let repository = PlaybackRepository(context: container.mainContext, defaults: defaults)
    let first = PlaybackIdentity(
      openLibraryWorkID: "OL123W",
      podibleID: "podible-123",
      manifestationID: 1
    )
    let second = PlaybackIdentity(
      openLibraryWorkID: "OL123W",
      podibleID: "podible-123",
      manifestationID: 2
    )

    XCTAssertEqual(repository.position(for: first), 321)
    XCTAssertEqual(repository.position(for: second), 0)

    let states = try container.mainContext.fetch(FetchDescriptor<PlaybackState>())
    XCTAssertEqual(states.count, 1)
    XCTAssertEqual(states.first?.canonicalID, "podible-123#manifestation-1")
  }

  @MainActor
  func testCanonicalZeroAdoptsNewerLegacyProgressDuringMigration() throws {
    let defaults = try isolatedDefaults(named: "CanonicalZeroMigration")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    let container = try playbackTestContainer()
    container.mainContext.insert(
      PlaybackState(
        canonicalID: "podible-123#manifestation-7",
        aliasesJSON: try JSONEncoder().encode(["podible-123#manifestation-7"]),
        bookPodibleID: "podible-123",
        manifestationID: 7,
        positionSeconds: 0,
        updatedAt: Date(timeIntervalSince1970: 1)
      )
    )
    container.mainContext.insert(
      PlaybackState(
        canonicalID: "OL123W#manifestation-7",
        aliasesJSON: try JSONEncoder().encode(["OL123W#manifestation-7"]),
        bookPodibleID: "podible-123",
        manifestationID: 7,
        positionSeconds: 321,
        updatedAt: Date(timeIntervalSince1970: 2)
      )
    )
    try container.mainContext.save()
    let repository = PlaybackRepository(context: container.mainContext, defaults: defaults)
    let identity = PlaybackIdentity(
      openLibraryWorkID: "OL123W",
      podibleID: "podible-123",
      manifestationID: 7
    )

    XCTAssertEqual(repository.position(for: identity), 321)
    let states = try container.mainContext.fetch(FetchDescriptor<PlaybackState>())
    XCTAssertEqual(states.count, 1)
    XCTAssertEqual(states.first?.canonicalID, identity.canonicalID)
  }

  @MainActor
  func testPlaybackIdentityResolverDecodesEachPlaybackPayloadOnce() throws {
    let playbackJSON = try JSONEncoder().encode(
      PodiblePlayback(
        audio: PodiblePlaybackAudio(
          manifestationId: 42,
          label: nil,
          editionNote: nil,
          streamUrl: "https://example.com/audio",
          chaptersUrl: "https://example.com/chapters",
          transcriptUrl: nil,
          mimeType: "audio/mpeg",
          durationMs: 1_000,
          sizeBytes: 100
        ),
        ebook: nil
      )
    )
    let book = LibraryBook(
      podibleId: "book",
      openLibraryWorkID: "OL1W",
      title: "Book",
      playbackJSON: playbackJSON
    )
    let resolver = PlaybackIdentityResolver()

    for _ in 0..<100 {
      XCTAssertEqual(resolver.identity(for: book).manifestationID, 42)
    }
    XCTAssertEqual(resolver.decodeCount, 1)
  }

  @MainActor
  func testPlaybackRepositoryReplaysRecoveryJournal() throws {
    let defaults = try isolatedDefaults(named: "Recovery")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    let container = try playbackTestContainer()
    let identity = PlaybackIdentity(canonicalID: "book")
    PlaybackRepository(context: container.mainContext, defaults: defaults).checkpoint(
      identity: identity, position: 321, duration: 900, playbackRate: 1.25, flush: false)

    let restored = PlaybackRepository(context: container.mainContext, defaults: defaults)
    try restored.migrateLegacyState()

    XCTAssertEqual(restored.position(for: identity), 321)
  }

  @MainActor
  func testMarkReadDoesNotChangeRepositoryPosition() throws {
    let defaults = try isolatedDefaults(named: "MarkRead")
    defer { defaults.removePersistentDomain(forName: defaultsSuiteName(defaults)) }
    let container = try playbackTestContainer()
    let repository = PlaybackRepository(context: container.mainContext, defaults: defaults)
    let identity = PlaybackIdentity(canonicalID: "book")
    repository.checkpoint(
      identity: identity, position: 654, duration: 1_000, playbackRate: 1, flush: true)
    let localState = LocalBookState(bookPodibleId: "book")

    setReadState(true, on: localState)

    XCTAssertEqual(repository.position(for: identity), 654)
  }

  @MainActor
  private func intentRuntime() throws -> KindlingRuntime {
    let schema = Schema(versionedSchema: KindlingSchemaV4.self)
    let container = try ModelContainer(
      for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
    return KindlingRuntime(container: container, defaults: try isolatedDefaults(named: "Intents"))
  }

  private func intentAudio(_ id: Int) -> PodiblePlaybackAudio {
    PodiblePlaybackAudio(
      manifestationId: id, label: "Edition \(id)", editionNote: nil,
      streamUrl: "/audio/\(id)", chaptersUrl: "/chapters/\(id)", transcriptUrl: nil,
      mimeType: "audio/mp4", durationMs: 60000, sizeBytes: 100)
  }

  func testIntentCatalogKeepsStableEditionIDsAndExcludesEbooks() throws {
    let runtime = try intentRuntime()
    let book = LibraryBook(podibleId: "book", title: "Café Stories", narrator: "Ursula Reader")
    let audio = intentAudio(1)
    book.playbackJSON = try JSONEncoder().encode(
      PodiblePlayback(audio: audio, audioOptions: [audio, intentAudio(2)], ebook: nil))
    runtime.container.mainContext.insert(book)
    runtime.container.mainContext.insert(LibraryBook(podibleId: "ebook", title: "Only text"))
    let records = try runtime.catalog()
    XCTAssertEqual(Set(records.map(\.id)), ["book#manifestation-1", "book#manifestation-2"])
    XCTAssertTrue(records[0].matches("cafe ursula"))
    XCTAssertFalse(records[0].matches("unrelated"))
    XCTAssertFalse(records[0].matches("  "))
    XCTAssertEqual(try runtime.catalog().map(\.id), records.map(\.id))
  }

  func testIntentCatalogKeepsDownloadedOnlyBookAndReadState() throws {
    let runtime = try intentRuntime()
    let book = LibraryBook(podibleId: "local", title: "Local Book")
    let file = LibraryBookFile(
      podibleId: "file", filename: "book.m4b", format: .m4b,
      downloadStatus: .completed, localRelativePath: "local/book.m4b", book: book)
    runtime.container.mainContext.insert(book)
    runtime.container.mainContext.insert(file)
    book.files = [file]
    let state = LocalBookState(bookPodibleId: book.podibleId, isRead: true, book: book)
    runtime.container.mainContext.insert(state)
    book.localState = state
    let record = try XCTUnwrap(runtime.catalog().first)
    XCTAssertEqual(record.localPath, "local/book.m4b")
    XCTAssertTrue(record.finished)
  }

  func testIntentRejectsCompletedBookAndDoesNotStartAnotherSession() async throws {
    let runtime = try intentRuntime()
    let book = LibraryBook(podibleId: "finished", title: "Finished")
    book.playbackJSON = try JSONEncoder().encode(PodiblePlayback(audio: intentAudio(3), ebook: nil))
    runtime.container.mainContext.insert(book)
    let record = try XCTUnwrap(runtime.catalog().first)
    runtime.repository.checkpoint(
      identity: record.identity, position: 60, duration: 60, playbackRate: 1, flush: true)
    do {
      try await runtime.play(id: record.id)
      XCTFail("Finished book must not restart")
    } catch AudiobookIntentError.finished {}
    XCTAssertFalse(runtime.player.hasLoadedItem)
    do {
      try await runtime.resume()
      XCTFail("No unfinished book to resume")
    } catch AudiobookIntentError.noCurrentBook {}
  }

  func testIntentMissingBookDoesNotModifyPlayback() async throws {
    let runtime = try intentRuntime()
    do {
      try await runtime.play(id: "deleted")
      XCTFail("Deleted book must fail")
    } catch AudiobookIntentError.unavailable {}
    XCTAssertFalse(runtime.player.hasLoadedItem)
  }

  func testIntentDownloadedPlaybackFinishesWithoutAView() async throws {
    let runtime = try intentRuntime()
    let book = LibraryBook(podibleId: UUID().uuidString, title: "Offline intent test")
    runtime.container.mainContext.insert(book)
    let path = "intent-tests/\(UUID().uuidString).wav"
    let url = try LibraryStorage().url(forRelativePath: path)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url) }
    let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
    let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 800))
    buffer.frameLength = 800
    if let samples = buffer.floatChannelData {
      memset(samples[0], 0, 800 * MemoryLayout<Float>.size)
    }
    do {
      let file = try AVAudioFile(forWriting: url, settings: format.settings)
      try file.write(from: buffer)
    }
    let file = LibraryBookFile(
      podibleId: UUID().uuidString, filename: "test.wav", downloadStatus: .completed,
      localRelativePath: path, book: book)
    runtime.container.mainContext.insert(file)
    book.files = [file]
    let finished = expectation(forNotification: .audioPlayerDidFinishItem, object: runtime.player)
    try await runtime.play(id: book.podibleId)
    XCTAssertEqual(runtime.player.activeResumeID, book.podibleId)
    await fulfillment(of: [finished], timeout: 10)
    // The runtime's observer persists completion independently of ContentView.
    for _ in 0..<20 where book.localState?.isRead != true {
      try await Task.sleep(for: .milliseconds(20))
    }
    XCTAssertEqual(book.localState?.isRead, true)
    XCTAssertTrue(runtime.player.hasFinished)
    XCTAssertFalse(runtime.player.isPlaying)
    runtime.player.unload()
  }

  private func playbackTestContainer() throws -> ModelContainer {
    let configuration = ModelConfiguration(
      schema: Schema(versionedSchema: KindlingSchemaV2.self),
      isStoredInMemoryOnly: true
    )
    return try ModelContainer(
      for: Schema(versionedSchema: KindlingSchemaV2.self),
      migrationPlan: KindlingMigrationPlan.self,
      configurations: [configuration]
    )
  }

  private func isolatedDefaults(named name: String) throws -> UserDefaults {
    let suite = "KindlingTests.\(name).\(UUID().uuidString)"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defaults.set(suite, forKey: "test.suiteName")
    return defaults
  }

  private func defaultsSuiteName(_ defaults: UserDefaults) -> String {
    defaults.string(forKey: "test.suiteName") ?? ""
  }

  private func solidImage(red: UInt8, green: UInt8, blue: UInt8) throws -> CGImage {
    let width = 8
    let height = 8
    let bytesPerPixel = 4
    let bytesPerRow = width * bytesPerPixel
    var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)

    for offset in stride(from: 0, to: pixels.count, by: bytesPerPixel) {
      pixels[offset] = red
      pixels[offset + 1] = green
      pixels[offset + 2] = blue
      pixels[offset + 3] = 255
    }

    let data = Data(pixels) as CFData
    let provider = try XCTUnwrap(CGDataProvider(data: data))
    let bitmapInfo = CGBitmapInfo(
      rawValue: CGImageAlphaInfo.premultipliedLast.rawValue
        | CGBitmapInfo.byteOrder32Big.rawValue
    )
    return try XCTUnwrap(
      CGImage(
        width: width,
        height: height,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: bytesPerRow,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: bitmapInfo,
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
      )
    )
  }
}
