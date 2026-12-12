import Foundation
import SwiftUI

public enum BookCollectionFilter: String, CaseIterable, Identifiable, Sendable {
  case all
  case unread
  case read

  public var id: String { rawValue }

  public var title: String {
    switch self {
    case .all:
      "All"
    case .unread:
      "Unread"
    case .read:
      "Read"
    }
  }

  public func includes(_ book: BookTileViewData) -> Bool {
    switch self {
    case .all:
      true
    case .unread:
      book.isInLibrary && book.isRead == false
    case .read:
      book.isInLibrary && book.isRead
    }
  }

  public func filtered(_ books: [BookTileViewData]) -> [BookTileViewData] {
    books.filter(includes)
  }
}

public enum BookCollectionLayout: String, CaseIterable, Identifiable, Sendable {
  case grid
  case threeColumnGrid
  case list

  public var id: String { rawValue }
  public static var seriesDefault: Self { .list }

  public var title: String {
    switch self {
    case .grid:
      "Grid"
    case .threeColumnGrid:
      #if os(macOS)
        "Compact Grid"
      #else
        "3 Columns"
      #endif
    case .list:
      "List"
    }
  }

  public var systemImage: String {
    switch self {
    case .grid:
      "square.grid.2x2"
    case .threeColumnGrid:
      "square.grid.3x3"
    case .list:
      "list.bullet"
    }
  }
}

public struct ArtworkPalette: Hashable, Sendable {
  public let red: Double
  public let green: Double
  public let blue: Double
  private let primaryLight: ArtworkPaletteRGB
  private let primaryDark: ArtworkPaletteRGB
  private let secondaryLight: ArtworkPaletteRGB
  private let secondaryDark: ArtworkPaletteRGB

  public init(red: Double, green: Double, blue: Double) {
    let red = max(0, min(1, red))
    let green = max(0, min(1, green))
    let blue = max(0, min(1, blue))
    let base = ArtworkPaletteRGB(red: red, green: green, blue: blue)
    self.red = red
    self.green = green
    self.blue = blue
    self.primaryLight = base.adjustedToMeetContrast(
      7,
      against: .canvas(for: .light)
    )
    self.primaryDark = base.adjustedToMeetContrast(
      7,
      against: .canvas(for: .dark)
    )
    self.secondaryLight = base.adjustedToMeetContrast(
      4.5,
      against: .canvas(for: .light)
    )
    self.secondaryDark = base.adjustedToMeetContrast(
      4.5,
      against: .canvas(for: .dark)
    )
  }

  public static let fallback = ArtworkPalette(red: 0.20, green: 0.47, blue: 0.86)

  public var background: Color {
    Color(red: red, green: green, blue: blue).opacity(0.16)
  }

  public var progressFill: Color {
    Color(red: red, green: green, blue: blue).opacity(0.38)
  }

  public var foreground: Color {
    adaptiveColor(light: primaryLight, dark: primaryDark)
  }

  public var secondaryForeground: Color {
    adaptiveColor(light: secondaryLight, dark: secondaryDark)
  }

  public var currentHighlight: Color {
    Color(red: red, green: green, blue: blue).opacity(0.24)
  }

  public var completedHighlight: Color {
    Color(red: red, green: green, blue: blue).opacity(0.11)
  }
}

public struct BookTileViewData: Identifiable, Hashable, Sendable {
  public var id: String
  public var title: String
  public var author: String
  public var artworkURL: URL?
  public var usesSquareArtwork: Bool
  public var durationText: String?
  public var progress: Double?
  public var isInLibrary: Bool
  public var isRead: Bool
  public var isFavorite: Bool
  public var palette: ArtworkPalette
  public var seriesKey: String?
  public var seriesTitle: String?
  public var seriesPosition: Double?
  public var publishedYear: Int?
  public var narrator: String?
  public var description: String?

  public init(
    id: String,
    title: String,
    author: String,
    artworkURL: URL? = nil,
    usesSquareArtwork: Bool = false,
    durationText: String? = nil,
    progress: Double? = nil,
    isInLibrary: Bool = true,
    isRead: Bool = false,
    isFavorite: Bool = false,
    palette: ArtworkPalette = .fallback,
    seriesKey: String? = nil,
    seriesTitle: String? = nil,
    seriesPosition: Double? = nil,
    publishedYear: Int? = nil,
    narrator: String? = nil,
    description: String? = nil
  ) {
    self.id = id
    self.title = title
    self.author = author
    self.artworkURL = artworkURL
    self.usesSquareArtwork = usesSquareArtwork
    self.durationText = durationText
    self.progress = progress.map { min(max($0, 0), 1) }
    self.isInLibrary = isInLibrary
    self.isRead = isRead
    self.isFavorite = isFavorite
    self.palette = palette
    self.seriesKey = seriesKey
    self.seriesTitle = seriesTitle
    self.seriesPosition = seriesPosition
    self.publishedYear = publishedYear
    self.narrator = narrator
    self.description = description
  }

  public var canToggleFavorite: Bool {
    isInLibrary && !isRead && (progress ?? 0) == 0
  }

  public var secondaryMetadataText: String {
    guard let seriesPosition else { return author }
    return "\(author)  ·  \(KindlingUIFormatters.seriesPositionText(seriesPosition))"
  }
}

public struct BookActionViewData: Hashable, Sendable {
  public var canEmailToKindle: Bool
  public var isFavorite: Bool
  public var isRead: Bool
  public var canShare: Bool
  public var canDownload: Bool
  public var canPlay: Bool
  public var playTitle: String

  public init(
    canEmailToKindle: Bool = false,
    isFavorite: Bool = false,
    isRead: Bool = false,
    canShare: Bool = false,
    canDownload: Bool = false,
    canPlay: Bool = false,
    playTitle: String = "Play"
  ) {
    self.canEmailToKindle = canEmailToKindle
    self.isFavorite = isFavorite
    self.isRead = isRead
    self.canShare = canShare
    self.canDownload = canDownload
    self.canPlay = canPlay
    self.playTitle = playTitle
  }
}

public struct BookDetailViewData: Identifiable, Hashable, Sendable {
  public var id: String
  public var title: String
  public var author: String
  public var artworkURL: URL?
  public var usesSquareArtwork: Bool
  public var palette: ArtworkPalette
  public var durationText: String?
  public var progress: Double?
  public var seriesTitle: String?
  public var seriesPosition: Double?
  public var narrator: String?
  public var requestedBy: String?
  public var publishedYear: Int?
  public var description: String?

  public init(
    id: String,
    title: String,
    author: String,
    artworkURL: URL? = nil,
    usesSquareArtwork: Bool = false,
    palette: ArtworkPalette = .fallback,
    durationText: String? = nil,
    progress: Double? = nil,
    seriesTitle: String? = nil,
    seriesPosition: Double? = nil,
    narrator: String? = nil,
    requestedBy: String? = nil,
    publishedYear: Int? = nil,
    description: String? = nil
  ) {
    self.id = id
    self.title = title
    self.author = author
    self.artworkURL = artworkURL
    self.usesSquareArtwork = usesSquareArtwork
    self.palette = palette
    self.durationText = durationText
    self.progress = progress.map { min(max($0, 0), 1) }
    self.seriesTitle = seriesTitle
    self.seriesPosition = seriesPosition
    self.narrator = narrator
    self.requestedBy = requestedBy
    self.publishedYear = publishedYear
    self.description = description
  }

  public var metadataText: String? {
    let parts = [
      narrator.map { "Narrated by \($0)" },
      publishedYear.map(String.init),
    ].compactMap { $0 }
    return parts.isEmpty ? nil : parts.joined(separator: "    ")
  }

  public var seriesText: String? {
    guard let seriesTitle, seriesTitle.isEmpty == false else { return nil }
    if let seriesPosition {
      let position = KindlingUIFormatters.seriesPositionText(seriesPosition).dropFirst()
      return "\(seriesTitle) \(position)"
    }
    return seriesTitle
  }
}

public struct ChapterRowViewData: Identifiable, Hashable, Sendable {
  public var id: Int
  public var title: String
  public var durationText: String
  public var progress: Double
  public var isCompleted: Bool
  public var isCurrent: Bool

  public init(
    id: Int,
    title: String,
    durationText: String,
    progress: Double = 0,
    isCompleted: Bool = false,
    isCurrent: Bool = false
  ) {
    self.id = id
    self.title = title
    self.durationText = durationText
    self.progress = max(0, min(1, progress))
    self.isCompleted = isCompleted
    self.isCurrent = isCurrent
  }
}

public struct PlayerViewData: Hashable, Sendable {
  public var artworkURL: URL?
  public var palette: ArtworkPalette
  public var bookTitle: String
  public var author: String
  public var bookDescription: String
  public var bookCompletionPercent: Int
  public var bookProgress: Double
  public var bookRemainingText: String?
  public var currentChapterTitle: String?
  public var currentChapterProgress: Double
  public var currentChapterElapsedText: String
  public var currentChapterRemainingText: String
  public var isPlaying: Bool
  public var playbackRateText: String
  public var chapters: [ChapterRowViewData]
  public var transcriptStatusText: String?

  public init(
    artworkURL: URL? = nil,
    palette: ArtworkPalette = .fallback,
    bookTitle: String = "",
    author: String = "",
    bookDescription: String = "",
    bookCompletionPercent: Int = 0,
    bookProgress: Double = 0,
    bookRemainingText: String? = nil,
    currentChapterTitle: String? = nil,
    currentChapterProgress: Double = 0,
    currentChapterElapsedText: String = "0:00",
    currentChapterRemainingText: String = "-0:00",
    isPlaying: Bool = false,
    playbackRateText: String = "1x",
    chapters: [ChapterRowViewData] = [],
    transcriptStatusText: String? = nil
  ) {
    self.artworkURL = artworkURL
    self.palette = palette
    self.bookTitle = bookTitle
    self.author = author
    self.bookDescription = bookDescription
    self.bookCompletionPercent = max(0, min(100, bookCompletionPercent))
    self.bookProgress = max(0, min(1, bookProgress))
    self.bookRemainingText = bookRemainingText
    self.currentChapterTitle = currentChapterTitle
    self.currentChapterProgress = max(0, min(1, currentChapterProgress))
    self.currentChapterElapsedText = currentChapterElapsedText
    self.currentChapterRemainingText = currentChapterRemainingText
    self.isPlaying = isPlaying
    self.playbackRateText = playbackRateText
    self.chapters = chapters
    self.transcriptStatusText = transcriptStatusText
  }
}

public struct SeriesViewData: Identifiable, Hashable, Sendable {
  public var id: String
  public var title: String
  public var books: [BookTileViewData]

  public init(id: String, title: String, books: [BookTileViewData]) {
    self.id = id
    self.title = title
    self.books = Self.sortedBooks(books)
  }

  public static func groups(from books: [BookTileViewData]) -> [SeriesViewData] {
    let grouped = Dictionary(grouping: books) { book in
      book.seriesKey ?? book.seriesTitle ?? ""
    }

    return grouped.compactMap { key, books in
      guard key.isEmpty == false else { return nil }
      let title = books.first?.seriesTitle ?? key
      return SeriesViewData(id: key, title: title, books: books)
    }
    .sorted { lhs, rhs in
      lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
    }
  }

  public static func sortedBooks(_ books: [BookTileViewData]) -> [BookTileViewData] {
    books.sorted { lhs, rhs in
      switch (lhs.seriesPosition, rhs.seriesPosition) {
      case (let left?, let right?) where left != right:
        left < right
      case (_?, nil):
        true
      case (nil, _?):
        false
      default:
        lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
      }
    }
  }
}

public enum BookCollectionHelpers {
  public static func favorites(from books: [BookTileViewData]) -> [BookTileViewData] {
    books.filter(\.isFavorite)
  }
}

public enum ReadProgressPolicy {
  public static let completionThreshold: Double = 0.995

  public static func shouldMarkRead(currentTime: Double, duration: Double) -> Bool {
    guard duration.isFinite, duration > 0, currentTime.isFinite else { return false }
    return min(max(currentTime / duration, 0), 1) >= completionThreshold
  }
}

public enum KindlingUIFormatters {
  public static func durationText(seconds: Int?) -> String? {
    guard let seconds, seconds > 0 else { return nil }
    let hours = seconds / 3600
    let minutes = (seconds % 3600) / 60
    if hours > 0 {
      return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
    }
    return "\(minutes)m"
  }

  public static func playbackTime(_ seconds: Double) -> String {
    let totalSeconds = max(0, Int(seconds.rounded()))
    let hours = totalSeconds / 3600
    let minutes = (totalSeconds % 3600) / 60
    let remainingSeconds = totalSeconds % 60
    if hours > 0 {
      return String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
    }
    return String(format: "%d:%02d", minutes, remainingSeconds)
  }

  public static func percent(currentTime: Double, duration: Double) -> Int {
    guard duration.isFinite, duration > 0, currentTime.isFinite else { return 0 }
    let progress = min(max(currentTime / duration, 0), 1)
    return Int((progress * 100).rounded())
  }

  public static func progress(currentTime: Double, duration: Double) -> Double {
    guard duration.isFinite, duration > 0, currentTime.isFinite else { return 0 }
    return min(max(currentTime / duration, 0), 1)
  }

  public static func seriesPositionText(_ value: Double) -> String {
    if value.rounded() == value {
      return "#\(Int(value))"
    }
    return "#\(String(format: "%.1f", value))"
  }
}

public struct BookCollectionView: View {
  public let books: [BookTileViewData]
  public let layout: BookCollectionLayout
  public let filter: BookCollectionFilter
  public let contentTopPadding: CGFloat
  public let onSelect: (BookTileViewData) -> Void
  public let onToggleRead: (BookTileViewData) -> Void
  public let onToggleFavorite: (BookTileViewData) -> Void
  public let onScrolledPastHeader: (Bool) -> Void
  private let artwork: ((BookTileViewData, CGFloat) -> AnyView)?

  public init(
    books: [BookTileViewData],
    layout: BookCollectionLayout,
    filter: BookCollectionFilter,
    contentTopPadding: CGFloat = 0,
    artwork: ((BookTileViewData, CGFloat) -> AnyView)? = nil,
    onSelect: @escaping (BookTileViewData) -> Void = { _ in },
    onToggleRead: @escaping (BookTileViewData) -> Void = { _ in },
    onToggleFavorite: @escaping (BookTileViewData) -> Void = { _ in },
    onScrolledPastHeader: @escaping (Bool) -> Void = { _ in }
  ) {
    self.books = books
    self.layout = layout
    self.filter = filter
    self.contentTopPadding = contentTopPadding
    self.artwork = artwork
    self.onSelect = onSelect
    self.onToggleRead = onToggleRead
    self.onToggleFavorite = onToggleFavorite
    self.onScrolledPastHeader = onScrolledPastHeader
  }

  public var body: some View {
    let filteredBooks = filter.filtered(books)
    Group {
      if filteredBooks.isEmpty {
        ContentUnavailableView("No Books", systemImage: "books.vertical")
      } else {
        switch layout {
        case .grid, .threeColumnGrid:
          let columnSpacing: CGFloat = layout == .threeColumnGrid ? 10 : 18
          #if os(macOS)
            let columns = [
              GridItem(
                .adaptive(
                  minimum: layout == .threeColumnGrid ? 120 : 160,
                  maximum: layout == .threeColumnGrid ? 150 : 200
                ),
                spacing: columnSpacing,
                alignment: .top
              )
            ]
          #else
            let columns = Array(
              repeating: GridItem(.flexible(), spacing: columnSpacing),
              count: layout == .threeColumnGrid ? 3 : 2
            )
          #endif
          ScrollView {
            LazyVGrid(
              columns: columns,
              spacing: layout == .threeColumnGrid ? 16 : 20
            ) {
              ForEach(filteredBooks) { book in
                BookGridTileView(
                  book: book,
                  artwork: { collectionArtwork(for: book, cornerRadius: $0) },
                  onSelect: { onSelect(book) },
                  onToggleRead: { onToggleRead(book) },
                  onToggleFavorite: { onToggleFavorite(book) }
                )
              }
            }
            .padding(.horizontal, layout == .threeColumnGrid ? 12 : 18)
            .padding(.top, contentTopPadding + 12)
            .padding(.bottom, 12)
          }
          .onScrollGeometryChange(
            for: Bool.self,
            of: { $0.contentOffset.y > 44 },
            action: { _, isScrolledPastHeader in
              onScrolledPastHeader(isScrolledPastHeader)
            }
          )
        case .list:
          ScrollView {
            LazyVStack(spacing: 0) {
              ForEach(filteredBooks) { book in
                BookListRowView(
                  book: book,
                  artwork: { collectionArtwork(for: book, cornerRadius: $0) },
                  onSelect: { onSelect(book) },
                  onToggleRead: { onToggleRead(book) },
                  onToggleFavorite: { onToggleFavorite(book) }
                )

                if book.id != filteredBooks.last?.id {
                  Divider()
                    .padding(.leading, 86)
                    .padding(.trailing, 18)
                }
              }
            }
            .padding(.top, contentTopPadding + 8)
            .padding(.bottom, 8)
          }
          .onScrollGeometryChange(
            for: Bool.self,
            of: { $0.contentOffset.y > 44 },
            action: { _, isScrolledPastHeader in
              onScrolledPastHeader(isScrolledPastHeader)
            }
          )
        }
      }
    }
  }

  private func collectionArtwork(for book: BookTileViewData, cornerRadius: CGFloat) -> AnyView {
    if let artwork {
      return artwork(book, cornerRadius)
    }

    return AnyView(
      CoverArtworkView(
        title: book.title,
        author: book.author,
        url: book.artworkURL,
        cornerRadius: cornerRadius
      )
    )
  }
}

public enum BookDoubleTapAction: Equatable, Sendable {
  case favorite
  case markRead
  case none
}

public func bookDoubleTapAction(for book: BookTileViewData) -> BookDoubleTapAction {
  guard book.isInLibrary else { return .none }
  if book.isRead { return .none }
  return book.isFavorite ? .markRead : .favorite
}

public struct BookGridTileView: View {
  public let book: BookTileViewData
  public let onSelect: () -> Void
  public let onToggleRead: () -> Void
  public let onToggleFavorite: () -> Void
  private let artwork: ((CGFloat) -> AnyView)?

  public init(
    book: BookTileViewData,
    artwork: ((CGFloat) -> AnyView)? = nil,
    onSelect: @escaping () -> Void = {},
    onToggleRead: @escaping () -> Void = {},
    onToggleFavorite: @escaping () -> Void = {}
  ) {
    self.book = book
    self.artwork = artwork
    self.onSelect = onSelect
    self.onToggleRead = onToggleRead
    self.onToggleFavorite = onToggleFavorite
  }

  public var body: some View {
    Group {
      if book.isInLibrary {
        tileContent
          .onTapGesture(count: 2, perform: performDoubleTapAction)
          .onTapGesture(perform: onSelect)
          .accessibilityAddTraits(.isButton)
          .accessibilityAction(.default, onSelect)
          .contextMenu {
            if book.canToggleFavorite {
              Button(
                book.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                systemImage: book.isFavorite ? "heart.slash" : "heart", action: onToggleFavorite)
            }
            Button(
              book.isRead ? "Mark as Unread" : "Mark as Read",
              systemImage: book.isRead ? "circle" : "checkmark.circle", action: onToggleRead)
          }
      } else {
        tileContent
      }
    }
  }

  private func performDoubleTapAction() {
    switch bookDoubleTapAction(for: book) {
    case .favorite:
      onToggleFavorite()
    case .markRead:
      onToggleRead()
    case .none:
      break
    }
  }

  private var tileContent: some View {
    VStack(alignment: .leading, spacing: 9) {
      CoverCropFrame(cornerRadius: 8) {
        artworkContent(cornerRadius: 8)
      }
      .aspectRatio(artworkAspectRatio, contentMode: .fit)
      .overlay {
        RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.08))
      }
      .shadow(color: .black.opacity(0.13), radius: 4, y: 2)
      .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 3) {
        Text(book.title)
          .font(.subheadline.weight(.semibold))
          .lineLimit(2)
        Text(book.secondaryMetadataText)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
        HStack(spacing: 5) {
          if !book.isInLibrary {
            Text("Not in Library")
          } else if book.isRead {
            Label("Finished", systemImage: "checkmark.circle.fill")
          } else if let progress = book.progress, progress > 0 {
            Label("\(Int((progress * 100).rounded()))% done", systemImage: "headphones")
          } else if let duration = book.durationText {
            Label(duration, systemImage: "headphones")
          }
          if book.isFavorite && book.canToggleFavorite {
            Image(systemName: "heart.fill").accessibilityLabel("Favorite")
          }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(book.palette.foreground)
        .padding(.top, 1)
      }
      .multilineTextAlignment(.leading)
      .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  private var artworkAspectRatio: CGFloat {
    book.usesSquareArtwork ? 1 : 2 / 3
  }

  @ViewBuilder
  private func artworkContent(cornerRadius: CGFloat) -> some View {
    if let artwork {
      artwork(cornerRadius)
    } else {
      CoverArtworkView(
        title: book.title,
        author: book.author,
        url: book.artworkURL,
        cornerRadius: cornerRadius
      )
    }
  }
}

public struct BookRailView: View {
  public let title: String
  public let books: [BookTileViewData]
  public let emptyMessage: String?
  public let onSelect: (BookTileViewData) -> Void
  public let onToggleRead: (BookTileViewData) -> Void
  public let onToggleFavorite: (BookTileViewData) -> Void
  public let onSeeAll: (() -> Void)?
  private let artwork: ((BookTileViewData, CGFloat) -> AnyView)?

  public init(
    title: String,
    books: [BookTileViewData],
    emptyMessage: String? = nil,
    artwork: ((BookTileViewData, CGFloat) -> AnyView)? = nil,
    onSelect: @escaping (BookTileViewData) -> Void = { _ in },
    onToggleRead: @escaping (BookTileViewData) -> Void = { _ in },
    onToggleFavorite: @escaping (BookTileViewData) -> Void = { _ in },
    onSeeAll: (() -> Void)? = nil
  ) {
    self.title = title
    self.books = books
    self.emptyMessage = emptyMessage
    self.artwork = artwork
    self.onSelect = onSelect
    self.onToggleRead = onToggleRead
    self.onToggleFavorite = onToggleFavorite
    self.onSeeAll = onSeeAll
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ShelfHeading(title: title, onSeeAll: onSeeAll)

      if books.isEmpty {
        Text(emptyMessage ?? "No books.")
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 18)
      } else {
        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(alignment: .top, spacing: 14) {
            ForEach(books) { book in
              BookGridTileView(
                book: book,
                artwork: artwork.map { provider in
                  { cornerRadius in provider(book, cornerRadius) }
                },
                onSelect: { onSelect(book) },
                onToggleRead: { onToggleRead(book) },
                onToggleFavorite: { onToggleFavorite(book) }
              )
              .frame(width: 140)
            }
          }
          .padding(.horizontal, 18)
          .padding(.vertical, 4)
        }
      }
    }
  }
}

public struct ArtworkMetadataStripView: View {
  public let text: String?
  public let palette: ArtworkPalette
  public let leadingSystemImage: String
  public let trailingText: String?
  public let trailingSystemImage: String?
  public let trailingAccessibilityLabel: String?
  public let onTrailing: (() -> Void)?

  public init(
    text: String?,
    palette: ArtworkPalette,
    leadingSystemImage: String = "music.note",
    trailingText: String? = nil,
    trailingSystemImage: String? = nil,
    trailingAccessibilityLabel: String? = nil,
    onTrailing: (() -> Void)? = nil
  ) {
    self.text = text
    self.palette = palette
    self.leadingSystemImage = leadingSystemImage
    self.trailingText = trailingText
    self.trailingSystemImage = trailingSystemImage
    self.trailingAccessibilityLabel = trailingAccessibilityLabel
    self.onTrailing = onTrailing
  }

  public var body: some View {
    HStack(spacing: 6) {
      Image(systemName: leadingSystemImage)
      if let text {
        Text(text)
          .monospacedDigit()
      }
      Spacer(minLength: 0)
      if let trailingText {
        Text(trailingText)
          .lineLimit(1)
          .minimumScaleFactor(0.7)
      }
      if let trailingSystemImage {
        if let onTrailing {
          Button(action: onTrailing) {
            Image(systemName: trailingSystemImage)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(trailingAccessibilityLabel ?? trailingText ?? "Action")
        } else {
          Image(systemName: trailingSystemImage)
            .accessibilityLabel(trailingAccessibilityLabel ?? trailingText ?? "Status")
        }
      }
    }
    .font(.caption2.weight(.semibold))
    .foregroundStyle(palette.foreground)
    .padding(.horizontal, 7)
    .padding(.vertical, 4)
    .background(palette.background, in: RoundedRectangle(cornerRadius: 3))
  }
}

public struct BookListRowView: View {
  public let book: BookTileViewData
  public let onSelect: () -> Void
  public let onToggleRead: () -> Void
  public let onToggleFavorite: () -> Void
  private let artwork: ((CGFloat) -> AnyView)?

  public init(
    book: BookTileViewData,
    artwork: ((CGFloat) -> AnyView)? = nil,
    onSelect: @escaping () -> Void = {},
    onToggleRead: @escaping () -> Void = {},
    onToggleFavorite: @escaping () -> Void = {}
  ) {
    self.book = book
    self.artwork = artwork
    self.onSelect = onSelect
    self.onToggleRead = onToggleRead
    self.onToggleFavorite = onToggleFavorite
  }

  public var body: some View {
    Group {
      if book.isInLibrary {
        rowContent
          .onTapGesture(count: 2, perform: performDoubleTapAction)
          .onTapGesture(perform: onSelect)
          .accessibilityAddTraits(.isButton)
          .accessibilityAction(named: "Open", onSelect)
      } else {
        rowContent
      }
    }
  }

  private func performDoubleTapAction() {
    switch bookDoubleTapAction(for: book) {
    case .favorite:
      onToggleFavorite()
    case .markRead:
      onToggleRead()
    case .none:
      break
    }
  }

  private var rowContent: some View {
    HStack(spacing: 12) {
      CoverCropFrame(cornerRadius: 5) {
        artworkContent(cornerRadius: 5)
      }
      .frame(width: 56, height: book.usesSquareArtwork ? 56 : 82)

      VStack(alignment: .leading, spacing: 4) {
        Text(book.title)
          .font(.headline)
          .lineLimit(2)
        Text(book.secondaryMetadataText)
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .lineLimit(1)
        if let durationText = book.durationText {
          Label(durationText, systemImage: "headphones")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
      Spacer(minLength: 0)
      if book.isInLibrary {
        if book.canToggleFavorite {
          Button(action: onToggleFavorite) {
            Image(systemName: book.isFavorite ? "heart.fill" : "heart")
              .frame(minWidth: 36, minHeight: 44)
              .accessibilityLabel(book.isFavorite ? "Remove from Favorites" : "Add to Favorites")
          }
          .buttonStyle(.plain)
        }
        Button(action: onToggleRead) {
          Image(systemName: book.isRead ? "checkmark.circle.fill" : "circle")
            .frame(minWidth: 36, minHeight: 44)
            .accessibilityLabel(book.isRead ? "Mark as unread" : "Mark as read")
        }
        .buttonStyle(.plain)
      } else {
        Text("Not in Library")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
    .foregroundStyle(.primary)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 18)
    .padding(.vertical, 12)
    .contentShape(Rectangle())
  }

  @ViewBuilder
  private func artworkContent(cornerRadius: CGFloat) -> some View {
    if let artwork {
      artwork(cornerRadius)
    } else {
      CoverArtworkView(
        title: book.title,
        author: book.author,
        url: book.artworkURL,
        cornerRadius: cornerRadius
      )
    }
  }
}

public struct BookDetailHeroView<Artwork: View, SeriesBar: View>: View {
  public let book: BookDetailViewData
  private let onAuthor: (() -> Void)?
  private let artwork: Artwork
  private let seriesBar: SeriesBar

  public init(
    book: BookDetailViewData,
    onAuthor: (() -> Void)? = nil,
    @ViewBuilder artwork: () -> Artwork,
    @ViewBuilder seriesBar: () -> SeriesBar
  ) {
    self.book = book
    self.onAuthor = onAuthor
    self.artwork = artwork()
    self.seriesBar = seriesBar()
  }

  public var body: some View {
    VStack(alignment: .center, spacing: 16) {
      artwork
        .frame(maxWidth: .infinity, alignment: .center)

      VStack(alignment: .center, spacing: 4) {
        Text(book.title)
          .font(.system(.title, design: .serif, weight: .bold))
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)

        ViewThatFits(in: .horizontal) {
          HStack(spacing: 16) {
            horizontalIdentityMetadata
          }

          VStack(spacing: 4) {
            verticalIdentityMetadata
          }
        }

        if let publishedYear = book.publishedYear {
          Text(String(publishedYear))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        if let narrator = book.narrator {
          Text("Narrated by \(narrator)")
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }

        if let requestedBy = book.requestedBy {
          Text("Requested by \(requestedBy)")
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
      }
    }
    .padding(.top, 8)
  }

  @ViewBuilder
  private var horizontalIdentityMetadata: some View {
    BookDetailAuthorView(author: book.author, onAuthor: onAuthor)
    if book.seriesTitle != nil {
      seriesBar
    }
  }

  @ViewBuilder
  private var verticalIdentityMetadata: some View {
    BookDetailAuthorView(author: book.author, onAuthor: onAuthor)
    seriesBar
  }
}

extension BookDetailHeroView where SeriesBar == EmptyView {
  public init(
    book: BookDetailViewData,
    onAuthor: (() -> Void)? = nil,
    @ViewBuilder artwork: () -> Artwork
  ) {
    self.init(book: book, onAuthor: onAuthor, artwork: artwork) {
      EmptyView()
    }
  }
}

public struct BookDetailSeriesBarView: View {
  public let text: String
  public let showsDisclosureIndicator: Bool

  public init(
    text: String,
    showsDisclosureIndicator: Bool = false
  ) {
    self.text = text
    self.showsDisclosureIndicator = showsDisclosureIndicator
  }

  public var body: some View {
    HStack(spacing: 3) {
      Text(text)
      if showsDisclosureIndicator {
        Image(systemName: "chevron.right")
          .font(.caption2.weight(.semibold))
          .accessibilityHidden(true)
      }
    }
    .font(.subheadline)
    .foregroundStyle(.secondary)
    .padding(.vertical, 2)
    .contentShape(Rectangle())
  }
}

public struct BookDetailTitleBlockView: View {
  public let book: BookDetailViewData
  private let onAuthor: (() -> Void)?

  public init(book: BookDetailViewData, onAuthor: (() -> Void)? = nil) {
    self.book = book
    self.onAuthor = onAuthor
  }

  public var body: some View {
    VStack(alignment: .center, spacing: 4) {
      Text(book.title)
        .font(.headline.weight(.bold))
        .multilineTextAlignment(.center)
      BookDetailAuthorView(author: book.author, onAuthor: onAuthor)
    }
    .frame(maxWidth: .infinity)
  }
}

private struct BookDetailAuthorView: View {
  let author: String
  let onAuthor: (() -> Void)?

  var body: some View {
    if let onAuthor {
      Button(action: onAuthor) {
        HStack(spacing: 3) {
          Text(author)
          Image(systemName: "chevron.right")
            .font(.caption2.weight(.semibold))
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .font(.subheadline)
      .foregroundStyle(.secondary)
      .multilineTextAlignment(.center)
      .accessibilityLabel("Works by \(author)")
    } else {
      Text(author)
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
  }
}

public struct BookDetailContentView: View {
  public let book: BookDetailViewData
  public let actions: BookActionViewData
  public let onSeries: () -> Void
  public let onAuthor: () -> Void
  public let onEmailToKindle: () -> Void
  public let onToggleFavorite: () -> Void
  public let onToggleRead: () -> Void
  public let onShare: () -> Void
  public let onDownload: () -> Void
  public let onPlay: () -> Void
  public let onMore: () -> Void

  public init(
    book: BookDetailViewData,
    actions: BookActionViewData,
    onSeries: @escaping () -> Void = {},
    onAuthor: @escaping () -> Void = {},
    onEmailToKindle: @escaping () -> Void = {},
    onToggleFavorite: @escaping () -> Void = {},
    onToggleRead: @escaping () -> Void = {},
    onShare: @escaping () -> Void = {},
    onDownload: @escaping () -> Void = {},
    onPlay: @escaping () -> Void = {},
    onMore: @escaping () -> Void = {}
  ) {
    self.book = book
    self.actions = actions
    self.onSeries = onSeries
    self.onAuthor = onAuthor
    self.onEmailToKindle = onEmailToKindle
    self.onToggleFavorite = onToggleFavorite
    self.onToggleRead = onToggleRead
    self.onShare = onShare
    self.onDownload = onDownload
    self.onPlay = onPlay
    self.onMore = onMore
  }

  public var body: some View {
    VStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          detailHero

          if let description = book.description, description.isEmpty == false {
            Text(description)
              .font(.footnote)
              .foregroundStyle(.primary)
              .fixedSize(horizontal: false, vertical: true)
              .padding(.top, 6)
          }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
      }

      BookActionToolbar(
        actions: actions,
        onEmailToKindle: onEmailToKindle,
        onToggleFavorite: onToggleFavorite,
        onToggleRead: onToggleRead,
        onShare: onShare,
        onDownload: onDownload,
        onPlay: onPlay,
        onMore: onMore
      )
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
    }
  }

  @ViewBuilder
  private var detailHero: some View {
    if let seriesText = book.seriesText {
      BookDetailHeroView(book: book, onAuthor: onAuthor) {
        detailArtwork
      } seriesBar: {
        Button(action: onSeries) {
          BookDetailSeriesBarView(text: seriesText)
        }
        .buttonStyle(.plain)
      }
    } else {
      BookDetailHeroView(book: book, onAuthor: onAuthor) {
        detailArtwork
      }
    }
  }

  private var detailArtwork: some View {
    CoverCropFrame(cornerRadius: 5) {
      CoverArtworkView(
        title: book.title,
        author: book.author,
        url: book.artworkURL,
        cornerRadius: 5
      )
    }
    .aspectRatio(book.usesSquareArtwork ? 1 : 2 / 3, contentMode: .fit)
    .frame(maxWidth: 216)
  }
}

public struct BookActionToolbar: View {
  public let actions: BookActionViewData
  public let onEmailToKindle: () -> Void
  public let onToggleFavorite: () -> Void
  public let onToggleRead: () -> Void
  public let onShare: () -> Void
  public let onDownload: () -> Void
  public let onPlay: () -> Void
  public let onMore: () -> Void

  public init(
    actions: BookActionViewData,
    onEmailToKindle: @escaping () -> Void = {},
    onToggleFavorite: @escaping () -> Void = {},
    onToggleRead: @escaping () -> Void = {},
    onShare: @escaping () -> Void = {},
    onDownload: @escaping () -> Void = {},
    onPlay: @escaping () -> Void = {},
    onMore: @escaping () -> Void = {}
  ) {
    self.actions = actions
    self.onEmailToKindle = onEmailToKindle
    self.onToggleFavorite = onToggleFavorite
    self.onToggleRead = onToggleRead
    self.onShare = onShare
    self.onDownload = onDownload
    self.onPlay = onPlay
    self.onMore = onMore
  }

  public var body: some View {
    HStack(spacing: 10) {
      if actions.canEmailToKindle {
        toolbarButton("paperplane", label: "Send to Kindle", action: onEmailToKindle)
      }
      toolbarButton(
        actions.isFavorite ? "heart.fill" : "heart",
        label: actions.isFavorite ? "Unfavorite" : "Favorite",
        action: onToggleFavorite
      )
      toolbarButton(
        actions.isRead ? "checkmark.circle.fill" : "circle",
        label: actions.isRead ? "Mark as unread" : "Mark as read",
        action: onToggleRead
      )
      if actions.canShare {
        toolbarButton("square.and.arrow.up", label: "Share", action: onShare)
      }
      if actions.canDownload {
        toolbarButton("ellipsis", label: "More", action: onMore)
      }
      Button(action: onPlay) {
        Label(actions.playTitle, systemImage: "play.fill")
          .font(.headline.weight(.semibold))
          .frame(maxWidth: .infinity)
          .frame(height: 44)
      }
      .buttonStyle(.borderedProminent)
      .buttonBorderShape(.capsule)
      .disabled(actions.canPlay == false)
    }
  }

  private func toolbarButton(
    _ systemImage: String,
    label: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .frame(width: 34, height: 44)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }
}

public struct SeriesContentView: View {
  public let series: SeriesViewData
  public let layout: BookCollectionLayout
  public let filter: BookCollectionFilter
  public let contentTopPadding: CGFloat
  public let onSelect: (BookTileViewData) -> Void
  public let onToggleRead: (BookTileViewData) -> Void
  public let onToggleFavorite: (BookTileViewData) -> Void
  private let artwork: ((BookTileViewData, CGFloat) -> AnyView)?

  public init(
    series: SeriesViewData,
    layout: BookCollectionLayout,
    filter: BookCollectionFilter,
    contentTopPadding: CGFloat = 0,
    artwork: ((BookTileViewData, CGFloat) -> AnyView)? = nil,
    onSelect: @escaping (BookTileViewData) -> Void = { _ in },
    onToggleRead: @escaping (BookTileViewData) -> Void = { _ in },
    onToggleFavorite: @escaping (BookTileViewData) -> Void = { _ in }
  ) {
    self.series = series
    self.layout = layout
    self.filter = filter
    self.contentTopPadding = contentTopPadding
    self.artwork = artwork
    self.onSelect = onSelect
    self.onToggleRead = onToggleRead
    self.onToggleFavorite = onToggleFavorite
  }

  public var body: some View {
    BookGroupContentView(
      title: series.title,
      books: series.books,
      layout: layout,
      filter: filter,
      contentTopPadding: contentTopPadding,
      artwork: artwork,
      onSelect: onSelect,
      onToggleRead: onToggleRead,
      onToggleFavorite: onToggleFavorite
    )
  }
}

public struct BookGroupContentView: View {
  public let title: String
  public let books: [BookTileViewData]
  public let layout: BookCollectionLayout
  public let filter: BookCollectionFilter
  public let contentTopPadding: CGFloat
  public let onSelect: (BookTileViewData) -> Void
  public let onToggleRead: (BookTileViewData) -> Void
  public let onToggleFavorite: (BookTileViewData) -> Void
  private let artwork: ((BookTileViewData, CGFloat) -> AnyView)?

  public init(
    title: String,
    books: [BookTileViewData],
    layout: BookCollectionLayout,
    filter: BookCollectionFilter,
    contentTopPadding: CGFloat = 0,
    artwork: ((BookTileViewData, CGFloat) -> AnyView)? = nil,
    onSelect: @escaping (BookTileViewData) -> Void = { _ in },
    onToggleRead: @escaping (BookTileViewData) -> Void = { _ in },
    onToggleFavorite: @escaping (BookTileViewData) -> Void = { _ in }
  ) {
    self.title = title
    self.books = books
    self.layout = layout
    self.filter = filter
    self.contentTopPadding = contentTopPadding
    self.artwork = artwork
    self.onSelect = onSelect
    self.onToggleRead = onToggleRead
    self.onToggleFavorite = onToggleFavorite
  }

  public var body: some View {
    BookCollectionView(
      books: books,
      layout: layout,
      filter: filter,
      contentTopPadding: contentTopPadding,
      artwork: artwork,
      onSelect: onSelect,
      onToggleRead: onToggleRead,
      onToggleFavorite: onToggleFavorite
    )
    .navigationTitle(title)
  }
}

public enum MiniPlayerPresentation: Hashable, Sendable {
  case expanded
  case inline

  public var artworkSize: CGFloat {
    switch self {
    case .expanded: 36
    case .inline: 30
    }
  }

  public var showsSkipForward: Bool {
    self == .expanded
  }
}

public struct MiniPlayerViewData: Hashable, Sendable {
  public var primaryText: String
  public var secondaryText: String
  public var isPlaying: Bool

  public init(primaryText: String, secondaryText: String, isPlaying: Bool) {
    self.primaryText = primaryText
    self.secondaryText = secondaryText
    self.isPlaying = isPlaying
  }
}

public struct MiniPlayerBarView<Artwork: View>: View {
  public let player: MiniPlayerViewData
  public let presentation: MiniPlayerPresentation
  public let onOpen: () -> Void
  public let onTogglePlayback: () -> Void
  public let onSkipForward: () -> Void
  private let artwork: Artwork

  public init(
    player: MiniPlayerViewData,
    presentation: MiniPlayerPresentation,
    onOpen: @escaping () -> Void = {},
    onTogglePlayback: @escaping () -> Void = {},
    onSkipForward: @escaping () -> Void = {},
    @ViewBuilder artwork: () -> Artwork
  ) {
    self.player = player
    self.presentation = presentation
    self.onOpen = onOpen
    self.onTogglePlayback = onTogglePlayback
    self.onSkipForward = onSkipForward
    self.artwork = artwork()
  }

  public var body: some View {
    HStack(spacing: presentation == .inline ? 8 : 10) {
      Button(action: onOpen) {
        HStack(spacing: 9) {
          artwork
            .frame(width: presentation.artworkSize, height: presentation.artworkSize)

          VStack(alignment: .leading, spacing: 1) {
            Text(player.primaryText)
              .font(.subheadline.weight(.semibold))
              .lineLimit(1)
            if player.secondaryText.isEmpty == false {
              Text(player.secondaryText)
                .font(.caption)
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Open Now Playing")

      miniPlayerButton(
        player.isPlaying ? "pause.fill" : "play.fill",
        label: player.isPlaying ? "Pause" : "Play",
        action: onTogglePlayback
      )

      if presentation.showsSkipForward {
        miniPlayerButton(
          "goforward.30",
          label: "Skip Forward 30 Seconds",
          action: onSkipForward
        )
      }
    }
    .foregroundStyle(Color.primary)
    .padding(.horizontal, presentation == .inline ? 6 : 10)
    .frame(height: presentation == .inline ? 44 : 52)
  }

  private func miniPlayerButton(
    _ systemImage: String,
    label: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .font(.body.weight(.semibold))
        .frame(width: 36, height: 40)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }
}

public enum PlayerContentTab: String, CaseIterable, Identifiable, Sendable {
  case cover = "Cover"
  case chapters = "Chapters"
  case transcript = "Transcript"

  public var id: String { rawValue }
}

public struct PlayerCoverContentView<Artwork: View>: View {
  public let player: PlayerViewData
  public let artworkMaxWidth: CGFloat?
  public let showsBookProgress: Bool
  public let showsChapterProgress: Bool
  private let artwork: Artwork

  public init(
    player: PlayerViewData,
    artworkMaxWidth: CGFloat? = 240,
    showsBookProgress: Bool = true,
    showsChapterProgress: Bool = true,
    @ViewBuilder artwork: () -> Artwork
  ) {
    self.player = player
    self.artworkMaxWidth = artworkMaxWidth
    self.showsBookProgress = showsBookProgress
    self.showsChapterProgress = showsChapterProgress
    self.artwork = artwork()
  }

  public var body: some View {
    VStack(spacing: 14) {
      if showsBookProgress {
        BookCompletionProgressView(player: player)
          .frame(maxWidth: artworkMaxWidth)
      }

      framedArtwork

      VStack(spacing: 4) {
        if !player.bookTitle.isEmpty {
          Text(player.bookTitle)
            .font(.system(.title2, design: .serif, weight: .bold))
            .accessibilityAddTraits(.isHeader)
        }
        if !player.author.isEmpty {
          Text(player.author)
            .font(.subheadline)
            .foregroundStyle(player.palette.secondaryForeground)
        }
      }
      .multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)

      if !player.bookDescription.isEmpty {
        DisclosureGroup("About this book") {
          Text(player.bookDescription)
            .font(.body)
            .foregroundStyle(Color.primary)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
        }
        .font(.subheadline.weight(.medium))
        .frame(maxWidth: 520)
        .padding(.horizontal, 8)
      }

      if showsChapterProgress {
        VStack(spacing: 6) {
          ProgressView(value: player.currentChapterProgress)
            .tint(player.palette.foreground)
          HStack {
            Text(player.currentChapterElapsedText)
            Spacer()
            Text(player.currentChapterRemainingText)
          }
          .font(.caption.monospacedDigit())
          .foregroundStyle(player.palette.secondaryForeground)
        }
      }
    }
    .foregroundStyle(player.palette.foreground)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
  }

  @ViewBuilder
  private var framedArtwork: some View {
    if let artworkMaxWidth {
      artwork
        .frame(maxWidth: artworkMaxWidth)
    } else {
      artwork
    }
  }
}

public struct BookCompletionProgressView: View {
  public let player: PlayerViewData

  public init(player: PlayerViewData) {
    self.player = player
  }

  public var body: some View {
    VStack(spacing: 7) {
      let percent = Text("\(player.bookCompletionPercent)%").fontWeight(.bold)
      if let remaining = player.bookRemainingText {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 10) {
            percent
            Spacer(minLength: 0)
            Text(remaining)
          }
          VStack(spacing: 3) {
            percent
            Text(remaining).multilineTextAlignment(.center)
          }
        }
      } else {
        Text("\(player.bookCompletionPercent)% of book completed")
      }
      ProgressView(value: player.bookProgress)
        .tint(player.palette.foreground)
        .accessibilityHidden(true)
    }
    .font(.caption.monospacedDigit())
    .foregroundStyle(player.palette.foreground)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("Book progress")
    .accessibilityValue(
      "\(player.bookCompletionPercent) percent, \(player.bookRemainingText ?? "")")
  }
}

public struct PlayerContentView: View {
  public let player: PlayerViewData
  public let selectedTab: PlayerContentTab
  public let onSelectTab: (PlayerContentTab) -> Void
  public let onPlayPause: () -> Void
  public let onBack: () -> Void
  public let onForward: () -> Void
  public let onSelectChapter: (ChapterRowViewData) -> Void

  public init(
    player: PlayerViewData,
    selectedTab: PlayerContentTab = .cover,
    onSelectTab: @escaping (PlayerContentTab) -> Void = { _ in },
    onPlayPause: @escaping () -> Void = {},
    onBack: @escaping () -> Void = {},
    onForward: @escaping () -> Void = {},
    onSelectChapter: @escaping (ChapterRowViewData) -> Void = { _ in }
  ) {
    self.player = player
    self.selectedTab = selectedTab
    self.onSelectTab = onSelectTab
    self.onPlayPause = onPlayPause
    self.onBack = onBack
    self.onForward = onForward
    self.onSelectChapter = onSelectChapter
  }

  public var body: some View {
    VStack(spacing: 14) {
      Picker("Player", selection: Binding(get: { selectedTab }, set: onSelectTab)) {
        ForEach(PlayerContentTab.allCases) { tab in
          Text(tab.rawValue).tag(tab)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()

      switch selectedTab {
      case .cover:
        PlayerCoverContentView(player: player) {
          CoverCropFrame(cornerRadius: 5) {
            CoverArtworkView(
              title: "",
              author: "",
              url: player.artworkURL,
              cornerRadius: 5
            )
          }
          .aspectRatio(1, contentMode: .fit)
        }
      case .chapters:
        ChapterListView(
          chapters: player.chapters,
          palette: player.palette,
          onSelectChapter: onSelectChapter
        )
      case .transcript:
        Text(player.transcriptStatusText ?? "Transcript")
          .font(.body)
          .foregroundStyle(player.palette.secondaryForeground)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }

      transportControls
    }
    .padding(16)
  }

  private var transportControls: some View {
    HStack(spacing: 26) {
      Button(action: onBack) {
        Image(systemName: "gobackward.15")
          .font(.title2.weight(.semibold))
      }
      Button(action: onPlayPause) {
        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
          .font(.system(size: 42, weight: .regular))
          .frame(width: 58, height: 58)
      }
      Button(action: onForward) {
        Image(systemName: "goforward.30")
          .font(.title2.weight(.semibold))
      }
      Text(player.playbackRateText)
        .font(.headline.weight(.semibold))
        .monospacedDigit()
        .frame(width: 42)
    }
    .foregroundStyle(player.palette.foreground)
  }
}

public struct ChapterListView: View {
  public let chapters: [ChapterRowViewData]
  public let palette: ArtworkPalette
  public let onSelectChapter: (ChapterRowViewData) -> Void
  public let onIsAtTopChange: (Bool) -> Void

  public init(
    chapters: [ChapterRowViewData],
    palette: ArtworkPalette = .fallback,
    onSelectChapter: @escaping (ChapterRowViewData) -> Void = { _ in },
    onIsAtTopChange: @escaping (Bool) -> Void = { _ in }
  ) {
    self.chapters = chapters
    self.palette = palette
    self.onSelectChapter = onSelectChapter
    self.onIsAtTopChange = onIsAtTopChange
  }

  public var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(spacing: 7) {
          ForEach(chapters) { chapter in
            ChapterRowView(
              chapter: chapter,
              palette: palette,
              onSelect: { onSelectChapter(chapter) }
            )
            .id(chapter.id)
          }
        }
        .padding(.vertical, 4)
      }
      // Position once when metadata arrives. Let the reader browse while audio advances.
      .onChange(of: chapters.contains(where: \.isCurrent), initial: true) { _, hasCurrent in
        if hasCurrent, let current = chapters.first(where: \.isCurrent) {
          proxy.scrollTo(current.id, anchor: .center)
        }
      }
    }
    .onScrollGeometryChange(
      for: Bool.self,
      of: { $0.contentOffset.y + $0.contentInsets.top <= 1 },
      action: { _, isAtTop in
        onIsAtTopChange(isAtTop)
      }
    )
  }
}

public struct ChapterRowView: View {
  public let chapter: ChapterRowViewData
  public let palette: ArtworkPalette
  public let onSelect: () -> Void

  public init(
    chapter: ChapterRowViewData,
    palette: ArtworkPalette = .fallback,
    onSelect: @escaping () -> Void = {}
  ) {
    self.chapter = chapter
    self.palette = palette
    self.onSelect = onSelect
  }

  public var body: some View {
    Button(action: onSelect) {
      HStack(spacing: 10) {
        Group {
          if chapter.isCurrent {
            Image(systemName: "waveform").fontWeight(.bold)
          } else if chapter.isCompleted {
            Image(systemName: "checkmark").foregroundStyle(.secondary)
          } else {
            Circle().strokeBorder(.secondary, lineWidth: 1).frame(width: 7, height: 7)
          }
        }
        .frame(width: 18)
        .accessibilityHidden(true)

        VStack(alignment: .leading, spacing: 7) {
          Text(chapter.title)
            .font(.subheadline.weight(chapter.isCurrent ? .semibold : .regular))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
          if chapter.isCurrent {
            Capsule()
              .fill(palette.background)
              .overlay(alignment: .leading) {
                GeometryReader { proxy in
                  Capsule().fill(palette.foreground).frame(
                    width: proxy.size.width * chapter.progress)
                }
              }
              .frame(height: 3)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        Text(chapter.durationText)
          .font(.caption.monospacedDigit())
          .fixedSize()
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 9)
      .frame(minHeight: 44)
      .background(
        chapter.isCurrent ? palette.background : .clear, in: RoundedRectangle(cornerRadius: 12)
      )
      .foregroundStyle(chapter.isCurrent ? palette.foreground : Color.primary)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(chapter.isCurrent ? .isSelected : [])
    .accessibilityValue(
      chapter.isCurrent
        ? "\(Int(chapter.progress * 100))% complete" : chapter.isCompleted ? "Completed" : ""
    )
    .accessibilityHint("Jump to the start of this chapter")
  }
}

private struct CoverArtworkView: View {
  let title: String
  let author: String
  let url: URL?
  let cornerRadius: CGFloat

  var body: some View {
    Group {
      if let url {
        AsyncImage(url: url) { image in
          image
            .resizable()
            .scaledToFill()
        } placeholder: {
          placeholder
        }
      } else {
        placeholder
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
  }

  private var placeholder: some View {
    BookJacket(title: title, author: author)
  }
}

private struct CoverCropFrame<Artwork: View>: View {
  let cornerRadius: CGFloat
  private let artwork: Artwork

  init(cornerRadius: CGFloat, @ViewBuilder artwork: () -> Artwork) {
    self.cornerRadius = cornerRadius
    self.artwork = artwork()
  }

  var body: some View {
    GeometryReader { proxy in
      artwork
        .frame(width: proxy.size.width, height: proxy.size.height)
        .clipped()
    }
    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
  }
}
