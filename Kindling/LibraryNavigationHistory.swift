import SwiftUI

/// Keep one branch per tab. A pop (including the native Back button) retains the
/// rest of the branch. Opening a new destination replaces that forward history.
struct LibraryNavigationHistory {
  private var current = NavigationPath()
  #if os(macOS)
    private var forwardEnd: NavigationPath?
  #endif

  var path: NavigationPath {
    get { current }
    set {
      #if os(macOS)
        guard newValue != current else { return }
        if newValue.count < current.count, current.prefixPath(newValue.count) == newValue {
          if forwardEnd == nil { forwardEnd = current }
        } else {
          forwardEnd = nil
        }
      #endif
      current = newValue
    }
  }

  #if os(macOS)
    func canGo(_ direction: PageDirection) -> Bool {
      switch direction {
      case .back: !current.isEmpty
      case .forward: forwardEnd != nil
      }
    }

    mutating func go(_ direction: PageDirection) {
      guard canGo(direction) else { return }
      switch direction {
      case .back:
        path.removeLast()
      case .forward:
        guard let forwardEnd else { return }
        current = forwardEnd.prefixPath(current.count + 1)
        if current.count == forwardEnd.count { self.forwardEnd = nil }
      }
    }
  #endif
}

#if os(macOS)
  extension NavigationPath {
    fileprivate func prefixPath(_ length: Int) -> NavigationPath {
      var result = self
      result.removeLast(count - length)
      return result
    }
  }

  enum PageDirection {
    case back, forward

    init?(x: CGFloat, y: CGFloat, rightToLeft: Bool) {
      guard abs(x) > abs(y) else { return nil }
      self = (x > 0) != rightToLeft ? .back : .forward
    }
  }
#endif
