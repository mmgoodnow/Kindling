import SwiftUI

/// A stable jacket for titles whose artwork is missing or still loading.
public struct BookJacket: View {
  let title: String
  let author: String

  public init(title: String, author: String) {
    self.title = title
    self.author = author
  }

  public var body: some View {
    GeometryReader { proxy in
      let size = min(proxy.size.width, proxy.size.height * 0.8)
      let ink = Color(red: 1, green: 0.94, blue: 0.79)
      ZStack {
        coverPlaceholderColor(title: title, author: author)
        LinearGradient(
          colors: [.black.opacity(0.04), .black.opacity(0.42)],
          startPoint: .topLeading, endPoint: .bottomTrailing)
        Canvas { context, bounds in
          let center = CGPoint(x: bounds.width * 0.52, y: bounds.height * 1.15)
          for i in 0..<8 {
            let r = size * (0.42 + Double(i) * 0.048)
            let arc = Path(
              ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            context.stroke(arc, with: .color(ink.opacity(0.36)), lineWidth: size * 0.004)
          }
        }
        LinearGradient(
          stops: [
            .init(color: .black.opacity(0.35), location: 0),
            .init(color: .white.opacity(0.1), location: 0.034),
            .init(color: .black.opacity(0.22), location: 0.058),
            .init(color: .clear, location: 0.082),
          ], startPoint: .leading, endPoint: .trailing)
        if size > 40 {
          VStack(spacing: size * 0.06) {
            Text(title.isEmpty ? "Kindling" : title)
              .font(.system(size: size * 0.142, weight: .semibold, design: .serif))
              .lineLimit(4)
              .minimumScaleFactor(0.65)
              .foregroundStyle(.white)
            if !author.isEmpty {
              Rectangle().frame(width: size * 0.24, height: 1)
              Text(author.uppercased())
                .font(.system(size: size * 0.07, weight: .medium))
                .tracking(size * 0.008)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            }
          }
          .foregroundStyle(ink)
          .multilineTextAlignment(.center)
          .padding(.horizontal, size * 0.1)
          .padding(.leading, size * 0.04)
          .padding(.bottom, proxy.size.height * 0.15)
        }
      }
    }
    .clipped()
    .accessibilityHidden(true)
  }
}

private func coverPlaceholderColor(title: String, author: String) -> Color {
  let palette: [Color] = [
    Color(red: 0.36, green: 0.25, blue: 0.20),
    Color(red: 0.16, green: 0.33, blue: 0.52),
    Color(red: 0.46, green: 0.22, blue: 0.28),
    Color(red: 0.18, green: 0.43, blue: 0.36),
    Color(red: 0.42, green: 0.36, blue: 0.18),
    Color(red: 0.28, green: 0.28, blue: 0.48),
  ]
  var hash = 5381
  for scalar in (title + "|" + author).unicodeScalars {
    hash = ((hash << 5) &+ hash) &+ Int(scalar.value)
  }
  let index = Int(hash.magnitude % UInt(palette.count))
  return palette[index]
}
