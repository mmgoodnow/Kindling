import KindlingUI
import SwiftUI

struct LibraryHomeRailViewData: Identifiable {
  let collection: LibraryCollection
  let books: [BookTileViewData]

  var id: LibraryCollection { collection }
}

struct LibraryHomeScreenContent<Status: View, Card: View>: View {
  let rails: [LibraryHomeRailViewData]
  let artwork: (BookTileViewData, CGFloat) -> AnyView
  let onSelect: (BookTileViewData) -> Void
  let onToggleRead: (BookTileViewData) -> Void
  let onToggleFavorite: (BookTileViewData) -> Void
  let onSeeAll: (LibraryCollection) -> Void
  let card: (BookTileViewData) -> Card
  let status: Status

  init(
    rails: [LibraryHomeRailViewData],
    artwork: @escaping (BookTileViewData, CGFloat) -> AnyView,
    onSelect: @escaping (BookTileViewData) -> Void,
    onToggleRead: @escaping (BookTileViewData) -> Void,
    onToggleFavorite: @escaping (BookTileViewData) -> Void,
    onSeeAll: @escaping (LibraryCollection) -> Void,
    @ViewBuilder card: @escaping (BookTileViewData) -> Card,
    @ViewBuilder status: () -> Status
  ) {
    self.rails = rails
    self.artwork = artwork
    self.onSelect = onSelect
    self.onToggleRead = onToggleRead
    self.onToggleFavorite = onToggleFavorite
    self.onSeeAll = onSeeAll
    self.card = card
    self.status = status()
  }

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 20) {
        status
        ForEach(rails) { rail in
          if rail.collection == .continueReading {
            VStack(alignment: .leading, spacing: 8) {
              ShelfHeading(title: rail.collection.title, onSeeAll: { onSeeAll(rail.collection) })
              ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                  ForEach(rail.books) { book in
                    card(book)
                      .containerRelativeFrame(.horizontal) { width, _ in
                        min(500, width - (rail.books.count > 1 ? 24 : 0))
                      }
                  }
                }
                .scrollTargetLayout()
              }
              .contentMargins(.horizontal, 18, for: .scrollContent)
              .scrollTargetBehavior(.viewAligned)
            }
          } else if rail.books.count == 1, let book = rail.books.first {
            VStack(alignment: .leading, spacing: 0) {
              ShelfHeading(title: rail.collection.title, onSeeAll: { onSeeAll(rail.collection) })
              BookListRowView(
                book: book, artwork: { artwork(book, $0) },
                onSelect: { onSelect(book) },
                onToggleRead: { onToggleRead(book) },
                onToggleFavorite: { onToggleFavorite(book) })
            }
          } else if rails.count == 1 {
            ShelfHeading(title: rail.collection.title, onSeeAll: { onSeeAll(rail.collection) })
            LazyVGrid(
              columns: [
                GridItem(.adaptive(minimum: 138, maximum: 200), spacing: 16, alignment: .top)
              ],
              spacing: 24
            ) {
              ForEach(rail.books) { book in
                BookGridTileView(
                  book: book, artwork: { artwork(book, $0) },
                  onSelect: { onSelect(book) },
                  onToggleRead: { onToggleRead(book) },
                  onToggleFavorite: { onToggleFavorite(book) })
              }
            }
            .padding(.horizontal, 18)
          } else {
            BookRailView(
              title: rail.collection.title,
              books: rail.books,
              artwork: artwork,
              onSelect: onSelect,
              onToggleRead: onToggleRead,
              onToggleFavorite: onToggleFavorite,
              onSeeAll: { onSeeAll(rail.collection) }
            )
          }
        }
      }
      .padding(.top, 12)
      .padding(.bottom, 20)
    }
  }
}

struct LibraryCollectionScreenContent<Status: View, Controls: View, EmptyState: View>: View {
  let books: [BookTileViewData]
  let layout: BookCollectionLayout
  let filter: BookCollectionFilter
  let contentTopPadding: CGFloat
  let artwork: (BookTileViewData, CGFloat) -> AnyView
  let onSelect: (BookTileViewData) -> Void
  let onToggleRead: (BookTileViewData) -> Void
  let onToggleFavorite: (BookTileViewData) -> Void
  let onScrolledPastHeader: (Bool) -> Void
  let status: Status
  let controls: Controls
  let emptyState: EmptyState

  init(
    books: [BookTileViewData],
    layout: BookCollectionLayout,
    filter: BookCollectionFilter,
    contentTopPadding: CGFloat,
    artwork: @escaping (BookTileViewData, CGFloat) -> AnyView,
    onSelect: @escaping (BookTileViewData) -> Void,
    onToggleRead: @escaping (BookTileViewData) -> Void,
    onToggleFavorite: @escaping (BookTileViewData) -> Void,
    onScrolledPastHeader: @escaping (Bool) -> Void,
    @ViewBuilder status: () -> Status,
    @ViewBuilder controls: () -> Controls,
    @ViewBuilder emptyState: () -> EmptyState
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
    self.status = status()
    self.controls = controls()
    self.emptyState = emptyState()
  }

  var body: some View {
    Group {
      if books.isEmpty {
        VStack(spacing: 0) {
          status
          emptyState
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        populatedContent
      }
    }
  }

  @ViewBuilder
  private var populatedContent: some View {
    #if os(iOS)
      ZStack(alignment: .top) {
        bookCollection
        status
      }
    #else
      VStack(spacing: 0) {
        status
        controls
        bookCollection
      }
    #endif
  }

  private var bookCollection: some View {
    BookCollectionView(
      books: books,
      layout: layout,
      filter: filter,
      contentTopPadding: contentTopPadding,
      artwork: artwork,
      onSelect: onSelect,
      onToggleRead: onToggleRead,
      onToggleFavorite: onToggleFavorite,
      onScrolledPastHeader: onScrolledPastHeader
    )
  }
}
