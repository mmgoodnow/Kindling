#if os(macOS)
  import AppKit
  import SwiftUI

  extension FocusedValues {
    @Entry var libraryNavigation: Binding<LibraryNavigationHistory>?
  }

  struct LibraryNavigationCommands: Commands {
    @FocusedBinding(\.libraryNavigation) private var history

    var body: some Commands {
      CommandMenu("Go") {
        Button("Back", systemImage: "chevron.backward") {
          history?.go(.back)
        }
        .keyboardShortcut("[", modifiers: .command)
        .disabled(history?.canGo(.back) != true)

        Button("Forward", systemImage: "chevron.forward") {
          history?.go(.forward)
        }
        .keyboardShortcut("]", modifiers: .command)
        .disabled(history?.canGo(.forward) != true)
      }
    }
  }

  struct MacPageNavigation: View {
    @Binding var history: LibraryNavigationHistory
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var progress: CGFloat = 0

    var body: some View {
      PageEventReader(
        history: $history, progress: $progress, rightToLeft: layoutDirection == .rightToLeft
      )
      .overlay(alignment: progress > 0 ? .leading : .trailing) {
        if progress != 0 {
          Image(systemName: progress > 0 ? "chevron.backward" : "chevron.forward")
            .font(.title3.bold())
            .frame(width: 42, height: 42)
            .background(.regularMaterial, in: Circle())
            .shadow(color: .black.opacity(0.12), radius: 5)
            .padding(.horizontal, 12)
            .opacity(min(abs(progress) * 5, 1))
            .accessibilityHidden(true)
        }
      }
    }
  }

  /// Observe only the library window, leaving the SwiftUI stack and its scroll views
  /// in charge of hit testing, keyboard navigation and ordinary scrolling.
  private struct PageEventReader: NSViewRepresentable {
    @Binding var history: LibraryNavigationHistory
    @Binding var progress: CGFloat
    let rightToLeft: Bool

    func makeNSView(context: Context) -> ReaderView { ReaderView() }

    func updateNSView(_ view: ReaderView, context: Context) {
      view.reader = self
    }

    static func dismantleNSView(_ view: ReaderView, coordinator: ()) {
      view.stopMonitoring()
    }

    final class ReaderView: NSView {
      var reader: PageEventReader?
      private var monitor: Any?
      private var waitingForAxis = false

      override func hitTest(_ point: NSPoint) -> NSView? { nil }

      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopMonitoring()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.swipe, .scrollWheel]) {
          [weak self] event in
          guard let self, self.handle(event) else { return event }
          return nil
        }
      }

      func stopMonitoring() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        waitingForAxis = false
      }

      private func handle(_ event: NSEvent) -> Bool {
        if event.type == .scrollWheel && event.phase != .changed {
          waitingForAxis = false
        }
        guard let reader, let window, event.window === window, window.isKeyWindow,
          window.attachedSheet == nil, !isHiddenOrHasHiddenAncestor,
          bounds.contains(convert(event.locationInWindow, from: nil))
        else { return false }

        // AppKit delivers discrete page swipes directly, even when scroll-based
        // navigation is disabled in System Settings.
        if event.type == .swipe {
          guard
            let direction = PageDirection(
              x: event.deltaX, y: event.deltaY, rightToLeft: reader.rightToLeft),
            reader.history.canGo(direction)
          else { return false }
          reader.history.go(direction)
          return true
        }

        guard NSEvent.isSwipeTrackingFromScrollEventsEnabled, event.hasPreciseScrollingDeltas,
          event.momentumPhase.isEmpty
        else { return false }
        // Decide once, at the first nonzero movement. Reaching a shelf edge or
        // drifting sideways mid-scroll must not turn a scroll into a page swipe.
        if event.phase == .began { waitingForAxis = true }
        let x = event.scrollingDeltaX
        let y = event.scrollingDeltaY
        guard waitingForAxis, x != 0 || y != 0 else { return false }
        waitingForAxis = false
        guard let direction = PageDirection(x: x, y: y, rightToLeft: reader.rightToLeft),
          reader.history.canGo(direction), !canScrollHorizontally(event, in: window)
        else { return false }

        let initialPath = reader.history.path
        event.trackSwipeEvent(
          options: [.lockDirection, .clampGestureAmount],
          dampenAmountThresholdMin: x < 0 ? -1 : 0, max: x > 0 ? 1 : 0
        ) {
          [weak self, weak window] amount, phase, complete, stop in
          guard let self, self.monitor != nil, let window, self.window === window,
            window.isKeyWindow, window.attachedSheet == nil, reader.history.path == initialPath
          else {
            reader.progress = 0
            stop.pointee = true
            return
          }
          if phase == .cancelled {
            reader.progress = 0
            stop.pointee = true
          } else if complete {
            reader.progress = 0
            if abs(amount) >= 1 {
              reader.history.go(direction)
            }
          } else {
            reader.progress = direction == .back ? abs(amount) : -abs(amount)
          }
        }
        return true
      }

      private func canScrollHorizontally(_ event: NSEvent, in window: NSWindow) -> Bool {
        guard let content = window.contentView else { return false }
        let point =
          content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        var view = content.hitTest(point)
        while let candidate = view {
          if let scroll = candidate as? NSScrollView {
            let clip = scroll.contentView
            let document = clip.documentRect
            if event.scrollingDeltaX > 0 {
              if clip.bounds.minX > document.minX + 0.5 { return true }
            } else if clip.bounds.maxX < document.maxX - 0.5 {
              return true
            }
          }
          view = candidate.superview
        }
        return false
      }
    }
  }
#endif
