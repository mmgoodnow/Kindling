import AVFoundation
import Foundation

#if os(iOS)
  import MediaPlayer
  import UIKit
#endif

extension Notification.Name {
  static let audioPlayerDidFinishItem = Notification.Name("AudioPlayerController.didFinishItem")
}

@MainActor
final class AudioPlayerController: ObservableObject {
  final class PlaybackProgressState: ObservableObject {
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    /// Total seconds of contiguous data buffered ahead of the playhead.
    /// Always 0 for fully-local files (which have everything available).
    @Published var bufferedSeconds: Double = 0
  }

  private enum ResumeStore {
    static let keyPrefix = "audioPlayer.resumePosition."
    static let sessionKey = "audioPlayer.lastSession"
    static let playbackRateKey = "audioPlayer.playbackRate"
  }

  private struct PersistedSession: Codable {
    let resumeID: String
    let podibleID: String?
    let manifestationID: Int?
    let fileRelativePath: String?
    let streamingURLString: String?
    let title: String
    let author: String
    let description: String
    let artworkURLString: String?
  }

  private static let resumeRewindSeconds: Double = 2.5

  struct Chapter: Identifiable, Equatable {
    let id: Int
    let title: String
    let startTime: Double
    let duration: Double
  }

  enum TranscriptLoadState: Equatable {
    case idle
    case loading
    case generating
    case loaded(wordCount: Int)
    case unavailable(String)
    case failed(String)
  }

  @Published private(set) var hasFinished = false
  @Published var isPlaying: Bool = false
  @Published var title: String = ""
  @Published var author: String = ""
  @Published var bookDescription: String = ""
  @Published var artworkURL: URL?
  @Published var chapters: [Chapter] = []
  @Published var transcript: PodibleTranscript?
  @Published var transcriptLoadState: TranscriptLoadState = .idle
  @Published var playbackRate: Double
  @Published private(set) var seekHistory: [Double] = []
  @Published private(set) var activeResumeID: String?
  /// True when AVPlayer wants to play but is waiting on the network (typical
  /// during initial buffering of streamed content or after a network stall).
  @Published private(set) var isStalled: Bool = false

  let progress = PlaybackProgressState()

  private var player: AVPlayer?
  private let defaults: UserDefaults
  private let playbackRepository: PlaybackRepository?
  private var timeObserver: Any?
  private var endObserver: NSObjectProtocol?
  private var chapterLoadTask: Task<Void, Never>?
  private var currentPlaybackIdentity: PlaybackIdentity?
  private var currentFileURL: URL?
  private var loadedRangesObservation: NSKeyValueObservation?
  private var timeControlObservation: NSKeyValueObservation?
  private var itemStatusObservation: NSKeyValueObservation?
  private var pendingResumeSeekSeconds: Double?
  private var pendingPlayRequest = false
  private var lastPersistedPositionAt: TimeInterval = 0
  private var lastBufferRefreshAt: CFTimeInterval = 0
  private var pendingBufferRefresh: Bool = false
  /// Retained because `AVURLAsset.resourceLoader.setDelegate(_:queue:)`
  /// holds the delegate weakly. Releasing this kills streaming mid-playback.
  private var streamingLoader: StreamingAssetLoader?
  #if os(iOS)
    private var artworkLoadTask: Task<Void, Never>?
    private var artworkAccessToken: String?
    private var interruptionObserver: NSObjectProtocol?
    private var shouldResumeAfterInterruption = false
    private var lastNowPlayingInfoUpdateAt: TimeInterval = 0
  #endif

  init(defaults: UserDefaults = .standard, repository: PlaybackRepository? = nil) {
    self.defaults = defaults
    self.playbackRepository = repository
    let savedRate =
      repository?.playbackRate(for: nil)
      ?? (defaults.object(forKey: ResumeStore.playbackRateKey) as? NSNumber)?.doubleValue
      ?? 1
    self.playbackRate = Self.clampedPlaybackRate(savedRate)
    #if os(iOS)
      configureRemoteCommands()
      observeAudioInterruptions()
    #endif
  }

  deinit {
    chapterLoadTask?.cancel()
    MainActor.assumeIsolated {
      resetObservers()
      #if os(iOS)
        artworkLoadTask?.cancel()
        teardownRemoteCommands()
        if let interruptionObserver {
          NotificationCenter.default.removeObserver(interruptionObserver)
        }
      #endif
    }
  }

  func load(
    url: URL,
    identity: PlaybackIdentity,
    title: String,
    author: String? = nil,
    description: String? = nil,
    artworkURL: URL? = nil,
    artworkAccessToken: String? = nil
  ) {
    streamingLoader = nil
    prepareForLoad(
      identity: identity,
      url: url,
      title: title,
      author: author,
      description: description,
      artworkURL: artworkURL,
      artworkAccessToken: artworkAccessToken
    )
    let savedPosition = persistedPosition(for: identity)
    let player = AVPlayer(url: url)
    self.player = player
    finishLoad(
      player: player,
      savedPosition: savedPosition,
      chapterURL: url,
      artworkURL: artworkURL,
      observesBuffering: false
    )
  }

  /// Streams audio over HTTP using `StreamingAssetLoader` so the request
  /// carries an `Authorization: Bearer ...` header. `httpURL` is the real
  /// HTTPS URL of the audio file; the loader proxies range requests.
  func loadStreaming(
    httpURL: URL,
    accessToken: String?,
    identity: PlaybackIdentity,
    title: String,
    author: String? = nil,
    description: String? = nil,
    artworkURL: URL? = nil,
    artworkAccessToken: String? = nil,
    cache: StreamingAudioCache? = nil,
    onCacheCompleted: (@Sendable (StreamingAudioCache.CompletedFile) -> Void)? = nil
  ) {
    guard let proxyURL = StreamingAssetLoader.proxyURL(for: httpURL) else {
      // Fall back to plain load if we can't construct the custom-scheme URL.
      load(
        url: httpURL,
        identity: identity,
        title: title,
        author: author,
        description: description,
        artworkURL: artworkURL,
        artworkAccessToken: artworkAccessToken
      )
      return
    }

    let loader = StreamingAssetLoader(
      httpURL: httpURL,
      accessToken: accessToken,
      cache: cache,
      onCacheCompleted: onCacheCompleted
    )
    streamingLoader = loader
    prepareForLoad(
      identity: identity,
      url: httpURL,
      title: title,
      author: author,
      description: description,
      artworkURL: artworkURL,
      artworkAccessToken: artworkAccessToken
    )
    let savedPosition = persistedPosition(for: identity)

    let asset = AVURLAsset(url: proxyURL)
    asset.resourceLoader.setDelegate(loader, queue: .main)
    let item = AVPlayerItem(asset: asset)
    let player = AVPlayer(playerItem: item)
    self.player = player
    // Don't run `loadChapters` for streamed playback yet — it forces an
    // additional asset metadata load that may fetch the entire file from
    // the end-of-file chapter atom on m4b. Punted; chapters arrive when /
    // if the server-side chapter RPC is available via `applyRemoteChapters`.
    finishLoad(
      player: player,
      savedPosition: savedPosition,
      chapterURL: nil,
      artworkURL: artworkURL,
      observesBuffering: true
    )
  }

  private func prepareForLoad(
    identity: PlaybackIdentity,
    url: URL,
    title: String,
    author: String?,
    description: String?,
    artworkURL: URL?,
    artworkAccessToken: String?
  ) {
    persistCurrentPosition(force: true)
    resetObservers()
    chapterLoadTask?.cancel()
    #if os(iOS)
      artworkLoadTask?.cancel()
    #endif
    currentPlaybackIdentity = identity
    playbackRate = resumeRate(for: identity)
    activeResumeID = identity.canonicalID
    currentFileURL = url
    self.title = title
    self.author = author ?? ""
    self.bookDescription = description ?? ""
    self.artworkURL = artworkURL
    #if os(iOS)
      self.artworkAccessToken = artworkAccessToken
    #endif
    progress.currentTime = persistedPosition(for: identity)
    let completedDuration = completedDuration(for: identity)
    hasFinished = completedDuration != nil
    progress.duration = completedDuration ?? 0
    lastPersistedPositionAt = 0
    self.isPlaying = false
    self.chapters = []
    self.transcript = nil
    self.transcriptLoadState = .idle
    self.seekHistory = []
    #if os(iOS)
      lastNowPlayingInfoUpdateAt = 0
    #endif

    #if os(iOS)
      let session = AVAudioSession.sharedInstance()
      try? session.setCategory(.playback, mode: .spokenAudio)
      try? session.setActive(true)
    #endif
  }

  private func finishLoad(
    player: AVPlayer,
    savedPosition: Double,
    chapterURL: URL?,
    artworkURL: URL?,
    observesBuffering: Bool
  ) {
    persistSession()
    if hasFinished { pendingPlayRequest = false }
    let resumePosition =
      pendingPlayRequest && savedPosition > 0
      ? max(0, savedPosition - Self.resumeRewindSeconds)
      : savedPosition
    if resumePosition > 0 {
      scheduleResumeSeek(to: resumePosition, on: player)
    }
    attachTimeObserver(to: player)
    if observesBuffering {
      attachStreamingObservers(to: player)
    }
    observeEndOfPlayback(for: player)
    if let chapterURL {
      loadChapters(from: chapterURL)
    }
    #if os(iOS)
      updateNowPlayingInfo()
      loadNowPlayingArtwork(from: artworkURL)
    #endif
    startPlaybackIfReady()
  }

  func play() {
    guard hasFinished == false, isPlaying == false, pendingPlayRequest == false else { return }
    pendingPlayRequest = true
    if shouldRewindOnResume {
      let rewindTarget = max(0, progress.currentTime - Self.resumeRewindSeconds)
      progress.currentTime = rewindTarget
      persistCurrentPosition(force: true)
      if let player {
        scheduleResumeSeek(to: rewindTarget, on: player)
      }
    }
    startPlaybackIfReady()
  }

  private func startPlaybackIfReady() {
    guard hasFinished == false, pendingPlayRequest, pendingResumeSeekSeconds == nil, let player
    else { return }
    pendingPlayRequest = false
    player.play()
    player.rate = Float(playbackRate)
    isPlaying = true
    #if os(iOS)
      updateNowPlayingInfo()
    #endif
  }

  /// Intent completion means the item became playable, not merely that loading was requested.
  func playForIntent() async throws {
    guard let identity = activeResumeID, player?.currentItem != nil else {
      throw AudiobookIntentError.unavailable
    }
    guard !hasFinished else { throw AudiobookIntentError.finished }
    play()
    do {
      for _ in 0..<150 {
        try Task.checkCancellation()
        guard activeResumeID == identity else { throw CancellationError() }
        if player?.currentItem?.status == .failed {
          throw player?.currentItem?.error ?? AudiobookIntentError.unavailable
        }
        if isPlaying || hasFinished { return }
        try await Task.sleep(for: .milliseconds(100))
      }
      throw URLError(.timedOut)
    } catch {
      if activeResumeID == identity { pause() }
      throw error
    }
  }

  func pause() {
    pendingPlayRequest = false
    player?.pause()
    isPlaying = false
    persistCurrentPosition(force: true)
    #if os(iOS)
      updateNowPlayingInfo()
    #endif
  }

  func togglePlayback() {
    if isPlaying || pendingPlayRequest {
      pause()
    } else {
      play()
    }
  }

  func setPlaybackRate(_ rate: Double) {
    let clampedRate = Self.clampedPlaybackRate(rate)
    playbackRate = clampedRate
    defaults.set(clampedRate, forKey: ResumeStore.playbackRateKey)
    playbackRepository?.setPlaybackRate(clampedRate, identity: currentPlaybackIdentity)
    if isPlaying {
      player?.rate = Float(clampedRate)
    }
    #if os(iOS)
      updateNowPlayingInfo()
    #endif
  }

  func resumeRate(for identity: PlaybackIdentity) -> Double {
    Self.clampedPlaybackRate(playbackRepository?.playbackRate(for: identity) ?? playbackRate)
  }

  private static func clampedPlaybackRate(_ rate: Double) -> Double {
    min(max(rate, 0.5), 3.0)
  }

  func seek(to seconds: Double, recordHistory: Bool = true) {
    cancelPendingResumeSeek()
    let clampedSeconds: Double
    if progress.duration.isFinite, progress.duration > 0 {
      clampedSeconds = min(max(seconds, 0), progress.duration)
    } else {
      clampedSeconds = max(seconds, 0)
    }
    if recordHistory {
      rememberSeekOrigin(progress.currentTime)
    }
    if clampedSeconds < progress.duration { hasFinished = false }
    progress.currentTime = clampedSeconds
    persistCurrentPosition(force: true)

    let time = CMTime(seconds: clampedSeconds, preferredTimescale: 1_000)
    player?.currentItem?.cancelPendingSeeks()
    player?.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    #if os(iOS)
      updateNowPlayingInfo()
    #endif
  }

  func skip(by seconds: Double) {
    let target = max(0, progress.currentTime + seconds)
    seek(to: target)
  }

  func rememberCurrentPositionForSeek() {
    rememberSeekOrigin(progress.currentTime)
  }

  func restorePreviousSeek() {
    guard let previousTime = seekHistory.popLast() else { return }
    seek(to: previousTime, recordHistory: false)
  }

  func stop() {
    pendingPlayRequest = false
    player?.pause()
    isPlaying = false
    persistCurrentPosition(force: true)
    #if os(iOS)
      updateNowPlayingInfo()
    #endif
  }

  func unload() {
    persistCurrentPosition(force: true)
    stop()
    resetObservers()
    chapterLoadTask?.cancel()
    chapterLoadTask = nil
    player = nil
    currentFileURL = nil
    currentPlaybackIdentity = nil
    activeResumeID = nil
    hasFinished = false
    progress.currentTime = 0
    progress.duration = 0
    title = ""
    author = ""
    bookDescription = ""
    artworkURL = nil
    chapters = []
    transcript = nil
    seekHistory = []
    #if os(iOS)
      artworkAccessToken = nil
      MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    #endif
  }

  var hasLoadedItem: Bool {
    player != nil && title.isEmpty == false
  }

  #if os(iOS)
    /// Re-attempts artwork loading after authentication becomes available.
    /// A restored local session can be loaded before Podible has refreshed its token.
    func updateArtworkAccessToken(_ accessToken: String?) {
      guard hasLoadedItem else { return }
      artworkAccessToken = accessToken?.isEmpty == false ? accessToken : nil
      loadNowPlayingArtwork(from: artworkURL)
    }
  #endif

  var activePlaybackIdentity: PlaybackIdentity? {
    currentPlaybackIdentity
  }

  var currentTime: Double {
    progress.currentTime
  }

  var duration: Double {
    progress.duration
  }

  @discardableResult
  func restoreLastSession(accessToken: String? = nil) -> Bool {
    guard hasLoadedItem == false else { return false }
    guard let session = persistedSession() else { return false }

    if let fileRelativePath = session.fileRelativePath {
      guard let url = try? LibraryStorage().url(forRelativePath: fileRelativePath) else {
        clearPersistedSession()
        return false
      }
      guard FileManager.default.fileExists(atPath: url.path) else {
        clearPersistedSession()
        return false
      }

      load(
        url: url,
        identity: PlaybackIdentity(
          restoring: session.resumeID,
          podibleID: session.podibleID,
          manifestationID: session.manifestationID
        ),
        title: session.title,
        author: session.author.isEmpty ? nil : session.author,
        description: session.description.isEmpty ? nil : session.description,
        artworkURL: session.artworkURLString.flatMap(URL.init(string:)),
        artworkAccessToken: nil
      )
      return true
    }

    guard let streamingURLString = session.streamingURLString,
      let streamingURL = URL(string: streamingURLString)
    else {
      clearPersistedSession()
      return false
    }

    guard accessToken?.isEmpty == false else { return false }
    loadStreaming(
      httpURL: streamingURL,
      accessToken: accessToken,
      identity: PlaybackIdentity(
        restoring: session.resumeID,
        podibleID: session.podibleID,
        manifestationID: session.manifestationID
      ),
      title: session.title,
      author: session.author.isEmpty ? nil : session.author,
      description: session.description.isEmpty ? nil : session.description,
      artworkURL: session.artworkURLString.flatMap(URL.init(string:)),
      artworkAccessToken: accessToken
    )
    return true
  }

  var canRestorePreviousSeek: Bool {
    seekHistory.isEmpty == false
  }

  @MainActor
  func beginRemoteTranscriptLoad(for identity: PlaybackIdentity) {
    guard currentPlaybackIdentity?.matches(identity.canonicalID) == true else { return }
    transcript = nil
    transcriptLoadState = .loading
  }

  @MainActor
  func beginRemoteTranscriptGeneration(for identity: PlaybackIdentity) {
    guard currentPlaybackIdentity?.matches(identity.canonicalID) == true else { return }
    transcript = nil
    transcriptLoadState = .generating
  }

  @MainActor
  func applyRemoteTranscript(_ transcript: PodibleTranscript?, for identity: PlaybackIdentity) {
    guard currentPlaybackIdentity?.matches(identity.canonicalID) == true else { return }
    self.transcript = transcript
    if let transcript {
      transcriptLoadState = .loaded(wordCount: transcript.words.count)
    } else {
      transcriptLoadState = .unavailable("No transcript is available for this audio edition yet.")
    }
  }

  @MainActor
  func applyRemoteTranscriptUnavailable(_ message: String, for identity: PlaybackIdentity) {
    guard currentPlaybackIdentity?.matches(identity.canonicalID) == true else { return }
    transcript = nil
    transcriptLoadState = .unavailable(message)
  }

  @MainActor
  func applyRemoteTranscriptFailure(_ message: String, for identity: PlaybackIdentity) {
    guard currentPlaybackIdentity?.matches(identity.canonicalID) == true else { return }
    transcript = nil
    transcriptLoadState = .failed(message)
  }

  @MainActor
  func applyRemoteChapters(_ markers: [PodibleChapterMarker], for identity: PlaybackIdentity) {
    guard currentPlaybackIdentity?.matches(identity.canonicalID) == true else { return }
    guard markers.isEmpty == false else { return }

    let sorted = markers.sorted { $0.startTime < $1.startTime }
    let nextChapters = sorted.enumerated().map { index, marker in
      let nextStart =
        sorted.indices.contains(index + 1)
        ? sorted[index + 1].startTime
        : progress.duration
      let duration = max(nextStart - marker.startTime, 0)
      return Chapter(
        id: index,
        title: Self.normalizedChapterTitle(marker.title, fallbackIndex: index),
        startTime: marker.startTime,
        duration: duration
      )
    }
    chapters = nextChapters
  }

  private func attachTimeObserver(to player: AVPlayer) {
    let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
    timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) {
      [weak self] time in
      guard let self, self.player === player, !self.hasFinished else { return }
      let seconds = time.seconds
      if seconds.isFinite {
        if let pendingResumeSeekSeconds,
          seconds < max(0, pendingResumeSeekSeconds - 1)
        {
          return
        }
        if abs(self.progress.currentTime - seconds) >= 0.1 {
          self.progress.currentTime = seconds
        }
        self.persistCurrentPosition()
        #if os(iOS)
          self.updateNowPlayingInfo(force: false)
        #endif
      }
      if let duration = player.currentItem?.duration.seconds, duration.isFinite {
        let durationChanged = abs(self.progress.duration - duration) >= 0.25
        if durationChanged {
          self.progress.duration = duration
        }
        #if os(iOS)
          if durationChanged {
            self.updateNowPlayingInfo()
          }
        #endif
      }
      // Only worth tracking buffered ahead while streaming.
      if self.loadedRangesObservation != nil {
        self.refreshBufferedSeconds()
      }
    }
  }

  private func attachStreamingObservers(to player: AVPlayer) {
    timeControlObservation = player.observe(\.timeControlStatus, options: [.new, .initial]) {
      [weak self] player, _ in
      DispatchQueue.main.async {
        guard let self, self.player === player else { return }
        switch player.timeControlStatus {
        case .waitingToPlayAtSpecifiedRate:
          self.isStalled = true
        default:
          self.isStalled = false
        }
      }
    }
    if let item = player.currentItem {
      loadedRangesObservation = item.observe(\.loadedTimeRanges, options: [.new]) {
        [weak self, weak player] _, _ in
        guard let player else { return }
        self?.scheduleBufferRefresh(for: player)
      }
    }
  }

  /// Throttles `refreshBufferedSeconds` to at most ~4Hz. The KVO callback
  /// can fire many times per second during initial buffering of a streamed
  /// asset; without throttling we'd flood the main queue with state writes.
  private func scheduleBufferRefresh(for player: AVPlayer) {
    DispatchQueue.main.async { [weak self] in
      guard let self, self.player === player else { return }
      if self.pendingBufferRefresh { return }
      let now = CACurrentMediaTime()
      let elapsed = now - self.lastBufferRefreshAt
      let interval: CFTimeInterval = 0.25
      if elapsed >= interval {
        self.lastBufferRefreshAt = now
        self.refreshBufferedSeconds()
      } else {
        self.pendingBufferRefresh = true
        DispatchQueue.main.asyncAfter(deadline: .now() + (interval - elapsed)) {
          [weak self, weak player] in
          guard let self, let player, self.player === player else { return }
          self.pendingBufferRefresh = false
          self.lastBufferRefreshAt = CACurrentMediaTime()
          self.refreshBufferedSeconds()
        }
      }
    }
  }

  private func refreshBufferedSeconds() {
    guard let item = player?.currentItem else {
      progress.bufferedSeconds = 0
      return
    }
    let currentSeconds = progress.currentTime
    // Find the loaded range containing the playhead and report how far past
    // the playhead it extends. Other islands of buffered data don't help us.
    var bufferedAhead: Double = 0
    for value in item.loadedTimeRanges {
      let range = value.timeRangeValue
      let start = range.start.seconds
      let end = (range.start + range.duration).seconds
      guard start.isFinite, end.isFinite else { continue }
      if currentSeconds >= start && currentSeconds <= end {
        bufferedAhead = max(bufferedAhead, end - currentSeconds)
      } else if start > currentSeconds {
        // No bridge between playhead and this future island — ignore.
      }
    }
    if abs(bufferedAhead - progress.bufferedSeconds) >= 0.25 {
      progress.bufferedSeconds = bufferedAhead
    }
  }

  private func observeEndOfPlayback(for player: AVPlayer) {
    endObserver = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemDidPlayToEndTime,
      object: player.currentItem,
      queue: .main
    ) { [weak self] _ in
      guard let self, self.player === player else { return }
      finishPlayback()
    }
  }

  func finishPlayback() {
    guard !hasFinished else { return }
    pendingPlayRequest = false
    cancelPendingResumeSeek()
    player?.pause()
    isPlaying = false
    isStalled = false
    let itemDuration = player?.currentItem?.duration.seconds ?? 0
    if itemDuration.isFinite, itemDuration > 0 { progress.duration = itemDuration }
    guard progress.duration.isFinite, progress.duration > 0 else { return }
    hasFinished = true
    progress.currentTime = progress.duration
    persistCurrentPosition(force: true)
    if let currentPlaybackIdentity {
      NotificationCenter.default.post(
        name: .audioPlayerDidFinishItem,
        object: self,
        userInfo: ["resumeID": currentPlaybackIdentity.canonicalID]
      )
    }
    #if os(iOS)
      shouldResumeAfterInterruption = false
      updateNowPlayingInfo()
    #endif
  }

  private func scheduleResumeSeek(to seconds: Double, on player: AVPlayer) {
    guard self.player === player else { return }
    let target = max(seconds, 0)
    pendingResumeSeekSeconds = target
    progress.currentTime = target
    itemStatusObservation?.invalidate()
    itemStatusObservation = nil

    guard let item = player.currentItem else {
      performResumeSeek(to: target, on: player)
      return
    }

    switch item.status {
    case .readyToPlay:
      performResumeSeek(to: target, on: player)
    case .failed:
      pendingResumeSeekSeconds = nil
      pendingPlayRequest = false
    case .unknown:
      itemStatusObservation = item.observe(\.status, options: [.new, .initial]) {
        [weak self, weak player] item, _ in
        guard let self, let player else { return }
        switch item.status {
        case .readyToPlay:
          DispatchQueue.main.async {
            guard self.player === player,
              let target = self.pendingResumeSeekSeconds
            else { return }
            self.performResumeSeek(to: target, on: player)
          }
        case .failed:
          DispatchQueue.main.async {
            guard self.player === player else { return }
            self.pendingResumeSeekSeconds = nil
            self.pendingPlayRequest = false
            self.itemStatusObservation?.invalidate()
            self.itemStatusObservation = nil
          }
        case .unknown:
          break
        @unknown default:
          break
        }
      }
    @unknown default:
      performResumeSeek(to: target, on: player)
    }
  }

  private func performResumeSeek(to seconds: Double, on player: AVPlayer) {
    let target = max(seconds, 0)
    let time = CMTime(seconds: target, preferredTimescale: 1_000)
    player.currentItem?.cancelPendingSeeks()
    player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
      DispatchQueue.main.async {
        guard let self, self.player === player else { return }
        self.pendingResumeSeekSeconds = nil
        self.itemStatusObservation?.invalidate()
        self.itemStatusObservation = nil
        guard finished else {
          self.pendingPlayRequest = false
          return
        }
        self.progress.currentTime = target
        self.startPlaybackIfReady()
        #if os(iOS)
          self.updateNowPlayingInfo()
        #endif
      }
    }
  }

  private func cancelPendingResumeSeek() {
    pendingResumeSeekSeconds = nil
    itemStatusObservation?.invalidate()
    itemStatusObservation = nil
  }

  private func resetObservers() {
    if let timeObserver {
      player?.removeTimeObserver(timeObserver)
      self.timeObserver = nil
    }
    if let endObserver {
      NotificationCenter.default.removeObserver(endObserver)
      self.endObserver = nil
    }
    loadedRangesObservation?.invalidate()
    loadedRangesObservation = nil
    timeControlObservation?.invalidate()
    timeControlObservation = nil
    itemStatusObservation?.invalidate()
    itemStatusObservation = nil
    pendingResumeSeekSeconds = nil
    isStalled = false
    progress.bufferedSeconds = 0
  }

  private func rememberSeekOrigin(_ seconds: Double) {
    let normalized: Double
    if progress.duration.isFinite, progress.duration > 0 {
      normalized = min(max(seconds, 0), progress.duration)
    } else {
      normalized = max(seconds, 0)
    }
    guard seekHistory.last.map({ abs($0 - normalized) < 0.25 }) != true else { return }
    seekHistory.append(normalized)
  }

  func isPlaybackFinished(for identity: PlaybackIdentity) -> Bool {
    if currentPlaybackIdentity == identity { return hasFinished }
    return completedDuration(for: identity) != nil
  }

  private func completedDuration(for identity: PlaybackIdentity) -> Double? {
    if let playbackRepository {
      return playbackRepository.completedDuration(for: identity)
    }
    return defaults.object(forKey: "audioPlayer.completedDuration." + identity.canonicalID)
      as? Double
  }

  func persistedProgress(identity: PlaybackIdentity, duration: Double?) -> Double? {
    guard let duration, duration.isFinite, duration > 0 else { return nil }
    if let activeResumeID,
      identity.matches(activeResumeID),
      progress.currentTime > 0,
      progress.currentTime < duration - 0.5
    {
      return min(max(progress.currentTime / duration, 0), 1)
    }
    let position = persistedPosition(for: identity, migrateAliases: false)
    guard position > 0, position < duration - 0.5 else { return nil }
    return min(max(position / duration, 0), 1)
  }

  func persistedLastPlayedAt(identity: PlaybackIdentity) -> Date? {
    playbackRepository?.lastPlayedAt(for: identity)
  }

  private func persistedPosition(
    for identity: PlaybackIdentity,
    migrateAliases: Bool = true
  ) -> Double {
    if let playbackRepository {
      return playbackRepository.position(for: identity)
    }
    let savedPositions = identity.migrationResumeIDs.compactMap { candidateResumeID in
      storedPersistedPosition(for: candidateResumeID).map { position in
        (resumeID: candidateResumeID, position: position)
      }
    }
    guard let restored = savedPositions.max(by: { $0.position < $1.position }) else { return 0 }

    if migrateAliases {
      defaults.set(restored.position, forKey: resumePositionKey(for: identity.canonicalID))
      for resumeID in identity.migrationResumeIDs where resumeID != identity.canonicalID {
        defaults.removeObject(forKey: resumePositionKey(for: resumeID))
      }
    }
    return restored.position
  }

  private func persistCurrentPosition(force: Bool = false) {
    guard let currentPlaybackIdentity else { return }
    let now = Date.timeIntervalSinceReferenceDate
    guard force || now - lastPersistedPositionAt >= 10 else { return }
    lastPersistedPositionAt = now
    playbackRepository?.checkpoint(
      identity: currentPlaybackIdentity,
      position: progress.currentTime,
      duration: progress.duration > 0 ? progress.duration : nil,
      playbackRate: playbackRate,
      flush: force
    )
    if playbackRepository == nil {
      let completionKey = "audioPlayer.completedDuration." + currentPlaybackIdentity.canonicalID
      if hasFinished {
        defaults.set(progress.duration, forKey: completionKey)
      } else {
        defaults.removeObject(forKey: completionKey)
      }
      defaults.set(
        progress.currentTime,
        forKey: resumePositionKey(for: currentPlaybackIdentity.canonicalID)
      )
    }
  }

  private func clearPersistedPosition() {
    guard let currentPlaybackIdentity else { return }
    clearPersistedPosition(for: currentPlaybackIdentity)
  }

  private func clearPersistedPosition(for identity: PlaybackIdentity) {
    playbackRepository?.clear(identity: identity)
    for resumeID in identity.migrationResumeIDs {
      defaults.removeObject(forKey: resumePositionKey(for: resumeID))
    }
  }

  private func clearPersistedPosition(for resumeID: String) {
    clearPersistedPosition(for: PlaybackIdentity(canonicalID: resumeID))
  }

  private func storedPersistedPosition(for resumeID: String) -> Double? {
    guard let value = defaults.object(forKey: resumePositionKey(for: resumeID)) else {
      return nil
    }
    if let number = value as? NSNumber {
      return number.doubleValue
    }
    return value as? Double
  }

  private func resumePositionKey(for resumeID: String) -> String {
    ResumeStore.keyPrefix + resumeID
  }

  private func persistSession() {
    guard let currentPlaybackIdentity, let currentFileURL else { return }
    let relativePath = try? LibraryStorage().relativePath(forFileURL: currentFileURL)
    let streamingURLString = relativePath == nil ? currentFileURL.absoluteString : nil
    guard relativePath != nil || streamingURLString != nil else {
      return
    }

    let session = PersistedSession(
      resumeID: currentPlaybackIdentity.canonicalID,
      podibleID: currentPlaybackIdentity.podibleID,
      manifestationID: currentPlaybackIdentity.manifestationID,
      fileRelativePath: relativePath,
      streamingURLString: streamingURLString,
      title: title,
      author: author,
      description: bookDescription,
      artworkURLString: artworkURL?.absoluteString
    )

    guard let data = try? JSONEncoder().encode(session) else { return }
    defaults.set(data, forKey: ResumeStore.sessionKey)
  }

  private func persistedSession() -> PersistedSession? {
    guard let data = defaults.data(forKey: ResumeStore.sessionKey) else { return nil }
    return try? JSONDecoder().decode(PersistedSession.self, from: data)
  }

  private func clearPersistedSession() {
    defaults.removeObject(forKey: ResumeStore.sessionKey)
  }

  private var shouldRewindOnResume: Bool {
    guard progress.currentTime > 0.5 else { return false }
    if progress.duration.isFinite, progress.duration > 0,
      progress.currentTime >= progress.duration - 0.5
    {
      return false
    }
    return true
  }

  #if os(iOS)
    private func observeAudioInterruptions() {
      interruptionObserver = NotificationCenter.default.addObserver(
        forName: AVAudioSession.interruptionNotification,
        object: AVAudioSession.sharedInstance(),
        queue: .main
      ) { [weak self] notification in
        self?.handleAudioInterruption(notification)
      }
    }

    private func handleAudioInterruption(_ notification: Notification) {
      guard
        let info = notification.userInfo,
        let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
        let interruptionType = AVAudioSession.InterruptionType(rawValue: rawType)
      else { return }

      switch interruptionType {
      case .began:
        shouldResumeAfterInterruption = isPlaying
        if isPlaying {
          pause()
        }
      case .ended:
        let rawOptions = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
        let shouldResume = shouldResumeAfterInterruption && options.contains(.shouldResume)
        shouldResumeAfterInterruption = false
        guard shouldResume else { return }

        let session = AVAudioSession.sharedInstance()
        try? session.setActive(true)
        play()
      @unknown default:
        shouldResumeAfterInterruption = false
      }
    }

    private func configureRemoteCommands() {
      let commandCenter = MPRemoteCommandCenter.shared()
      commandCenter.playCommand.isEnabled = true
      commandCenter.pauseCommand.isEnabled = true
      commandCenter.changePlaybackPositionCommand.isEnabled = true
      commandCenter.skipBackwardCommand.isEnabled = true
      commandCenter.skipForwardCommand.isEnabled = true
      commandCenter.seekBackwardCommand.isEnabled = true
      commandCenter.seekForwardCommand.isEnabled = true
      commandCenter.previousTrackCommand.isEnabled = true
      commandCenter.nextTrackCommand.isEnabled = true
      commandCenter.skipBackwardCommand.preferredIntervals = [15]
      commandCenter.skipForwardCommand.preferredIntervals = [30]
      commandCenter.playCommand.addTarget { [weak self] _ in
        guard let self else { return .commandFailed }
        self.play()
        return .success
      }
      commandCenter.pauseCommand.addTarget { [weak self] _ in
        guard let self else { return .commandFailed }
        self.pause()
        return .success
      }
      commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
        guard
          let self,
          let positionEvent = event as? MPChangePlaybackPositionCommandEvent
        else { return .commandFailed }
        self.seek(to: positionEvent.positionTime)
        return .success
      }
      commandCenter.skipBackwardCommand.addTarget { [weak self] _ in
        guard let self else { return .commandFailed }
        self.skip(by: -15)
        return .success
      }
      commandCenter.skipForwardCommand.addTarget { [weak self] _ in
        guard let self else { return .commandFailed }
        self.skip(by: 30)
        return .success
      }
      commandCenter.seekBackwardCommand.addTarget { [weak self] _ in
        guard let self else { return .commandFailed }
        self.skip(by: -15)
        return .success
      }
      commandCenter.seekForwardCommand.addTarget { [weak self] _ in
        guard let self else { return .commandFailed }
        self.skip(by: 30)
        return .success
      }
      commandCenter.previousTrackCommand.addTarget { [weak self] _ in
        guard let self else { return .commandFailed }
        self.skip(by: -15)
        return .success
      }
      commandCenter.nextTrackCommand.addTarget { [weak self] _ in
        guard let self else { return .commandFailed }
        self.skip(by: 30)
        return .success
      }
    }

    private func teardownRemoteCommands() {
      let commandCenter = MPRemoteCommandCenter.shared()
      commandCenter.playCommand.removeTarget(nil)
      commandCenter.pauseCommand.removeTarget(nil)
      commandCenter.changePlaybackPositionCommand.removeTarget(nil)
      commandCenter.skipBackwardCommand.removeTarget(nil)
      commandCenter.skipForwardCommand.removeTarget(nil)
      commandCenter.seekBackwardCommand.removeTarget(nil)
      commandCenter.seekForwardCommand.removeTarget(nil)
      commandCenter.previousTrackCommand.removeTarget(nil)
      commandCenter.nextTrackCommand.removeTarget(nil)
    }

    private func updateNowPlayingInfo(
      artwork: MPMediaItemArtwork? = nil,
      force: Bool = true
    ) {
      let now = Date.timeIntervalSinceReferenceDate
      guard force || now - lastNowPlayingInfoUpdateAt >= 10 else { return }
      lastNowPlayingInfoUpdateAt = now

      var nowPlayingInfo = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
      nowPlayingInfo[MPMediaItemPropertyTitle] = title
      nowPlayingInfo[MPMediaItemPropertyArtist] = author
      nowPlayingInfo[MPMediaItemPropertyPlaybackDuration] = progress.duration
      nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] = progress.currentTime
      nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? playbackRate : 0
      if let artwork {
        nowPlayingInfo[MPMediaItemPropertyArtwork] = artwork
      }
      MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
    }

    private func loadNowPlayingArtwork(from url: URL?) {
      guard let url else { return }
      artworkLoadTask = Task { [weak self] in
        var request = URLRequest(url: url)
        if let token = self?.artworkAccessToken, token.isEmpty == false {
          request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        guard
          let (data, response) = try? await URLSession.shared.data(for: request),
          (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
          let image = UIImage(data: data)
        else { return }
        let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        guard Task.isCancelled == false else { return }
        await MainActor.run { [weak self] in
          self?.updateNowPlayingInfo(artwork: artwork)
        }
      }
    }
  #endif

  private func loadChapters(from url: URL) {
    chapterLoadTask = Task { [weak self] in
      let chapters = await Self.extractChapters(from: url)
      guard Task.isCancelled == false else { return }
      await MainActor.run { [weak self] in
        self?.chapters = chapters
      }
    }
  }

  private static func extractChapters(from url: URL) async -> [Chapter] {
    let asset = AVURLAsset(url: url)

    do {
      let locales = try await asset.load(.availableChapterLocales)
      let metadataGroups = try await loadChapterMetadataGroups(
        from: asset,
        preferredLanguages: Locale.preferredLanguages,
        availableLocales: locales
      )

      var chapters: [Chapter] = []
      chapters.reserveCapacity(metadataGroups.count)

      for (index, group) in metadataGroups.enumerated() {
        let startTime = group.timeRange.start.seconds
        guard startTime.isFinite else { continue }

        let duration = group.timeRange.duration.seconds
        let title = await chapterTitle(for: group, index: index)
        chapters.append(
          Chapter(
            id: index,
            title: title,
            startTime: startTime,
            duration: duration.isFinite ? duration : 0
          )
        )
      }

      return chapters
    } catch {
      return []
    }
  }

  private static func loadChapterMetadataGroups(
    from asset: AVURLAsset,
    preferredLanguages: [String],
    availableLocales: [Locale]
  ) async throws -> [AVTimedMetadataGroup] {
    let preferredGroups: [AVTimedMetadataGroup] = try await withCheckedThrowingContinuation {
      continuation in
      asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: preferredLanguages) {
        groups,
        error in
        if let error {
          continuation.resume(throwing: error)
        } else {
          continuation.resume(returning: groups ?? [])
        }
      }
    }

    if preferredGroups.isEmpty == false {
      return preferredGroups
    }

    guard let locale = availableLocales.first else { return [] }
    return try await asset.loadChapterMetadataGroups(
      withTitleLocale: locale,
      containingItemsWithCommonKeys: []
    )
  }

  private static func chapterTitle(for group: AVTimedMetadataGroup, index: Int) async -> String {
    if let titleItem = AVMetadataItem.metadataItems(
      from: group.items,
      filteredByIdentifier: .commonIdentifierTitle
    ).first,
      let title = try? await titleItem.load(.stringValue),
      title.isEmpty == false
    {
      return normalizedChapterTitle(title, fallbackIndex: index)
    }

    return "Chapter \(index + 1)"
  }

  private static func normalizedChapterTitle(_ rawTitle: String, fallbackIndex: Int) -> String {
    let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.isEmpty == false else { return "Chapter \(fallbackIndex + 1)" }

    if let chapterNumber = Int(trimmed), trimmed.allSatisfy(\.isNumber) {
      return "Chapter \(chapterNumber)"
    }

    return trimmed
  }
}
