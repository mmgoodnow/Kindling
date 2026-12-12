import SwiftUI

public struct ShelfHeading: View {
  let title: String
  let onSeeAll: (() -> Void)?

  public init(title: String, onSeeAll: (() -> Void)?) {
    self.title = title
    self.onSeeAll = onSeeAll
  }

  public var body: some View {
    Group {
      if let onSeeAll {
        Button(action: onSeeAll) {
          HStack(spacing: 6) {
            Text(title)
            Image(systemName: "chevron.right")
              .font(.subheadline.bold())
              .foregroundStyle(.secondary)
          }
          .frame(minHeight: 44)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("See all \(title)")
      } else {
        Text(title)
      }
    }
    .font(.title3.bold())
    .accessibilityAddTraits(.isHeader)
    .padding(.horizontal, 18)
  }
}

public struct ListeningCard<Artwork: View>: View {
  let book: BookTileViewData
  let remaining: String?
  let isPlaying: Bool
  let onSelect: () -> Void
  let onResume: (() -> Void)?
  let artwork: Artwork
  @Environment(\.dynamicTypeSize) private var typeSize

  public init(
    book: BookTileViewData, remaining: String?, isPlaying: Bool,
    onSelect: @escaping () -> Void, onResume: (() -> Void)?,
    @ViewBuilder artwork: () -> Artwork
  ) {
    self.book = book
    self.remaining = remaining
    self.isPlaying = isPlaying
    self.onSelect = onSelect
    self.onResume = onResume
    self.artwork = artwork()
  }

  public var body: some View {
    let layout =
      typeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
      : AnyLayout(HStackLayout(spacing: 18))
    layout {
      Button(action: onSelect) {
        Color.clear
          .frame(width: 92, height: book.usesSquareArtwork ? 92 : 138)
          .overlay { artwork }
          .clipShape(RoundedRectangle(cornerRadius: 7))
          .shadow(color: .black.opacity(0.2), radius: 7, y: 4)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Details for \(book.title)")
      VStack(alignment: .leading, spacing: 12) {
        Button(action: onSelect) {
          VStack(alignment: .leading, spacing: 3) {
            Text(book.title)
              .font(.system(.title2, design: .serif, weight: .semibold))
              .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            Text(book.author).font(.subheadline).foregroundStyle(.secondary)
          }
          .multilineTextAlignment(.leading)
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        if let progress = book.progress {
          VStack(alignment: .leading, spacing: 5) {
            ProgressView(value: progress).tint(book.palette.foreground).accessibilityHidden(true)
            Text("\(Int((progress * 100).rounded()))%" + (remaining.map { "  ·  \($0)" } ?? ""))
              .font(.caption.monospacedDigit().weight(.medium))
              .foregroundStyle(book.palette.foreground)
          }
        }

        Button(action: onResume ?? onSelect) {
          Label(
            actionTitle,
            systemImage: onResume == nil ? "info.circle" : isPlaying ? "waveform" : "play.fill"
          )
          .font(.subheadline.bold())
          .padding(.horizontal, 16)
          .padding(.vertical, 8)
          .frame(minHeight: 44)
          .foregroundStyle(.background)
          .background(book.palette.foreground, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(actionTitle), \(book.title)")
      }
      .fixedSize(horizontal: false, vertical: true)
    }
    .padding(16)
    .background(
      LinearGradient(
        colors: [book.palette.background, book.palette.background.opacity(0.35)],
        startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 20)
    )
    .accessibilityElement(children: .contain)
  }

  private var actionTitle: String {
    guard onResume != nil else { return "Details" }
    return isPlaying ? "Now playing" : "Resume"
  }
}
