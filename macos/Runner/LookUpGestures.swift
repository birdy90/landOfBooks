import Cocoa

/// The ways to ask for a definition that work in other Mac apps: a force click or a
/// three-finger tap, whichever the user chose in System Settings, Control-Command-D,
/// and a double click. AppKit decides what counts as each.
final class LookUpGestures {
  private weak var window: NSWindow?
  /// Position in window coordinates, and whether a mouse button is still down.
  private let request: (NSPoint, String) -> Bool
  private var monitor: Any?
  /// One press asks only once, although it can arrive by two routes.
  private var hasFired = false
  private var isPressed = false
  /// The request of a double click waits for a moment: a third click selects the
  /// paragraph instead.
  private var doubleClick: DispatchWorkItem?

  init(window: NSWindow, request: @escaping (NSPoint, String) -> Bool) {
    self.window = window
    self.request = request
    let quickLook = NSEvent.EventTypeMask(rawValue: 1 << NSEvent.EventType.quickLook.rawValue)
    monitor = NSEvent.addLocalMonitorForEvents(
      matching: [.keyDown, .leftMouseDown, .leftMouseUp, .pressure, quickLook]
    ) { [weak self] event in
      guard let self, event.window === self.window else { return event }
      return self.handle(event) ? nil : event
    }
  }

  deinit { monitor.map(NSEvent.removeMonitor) }

  /// Returns true when the event must go no further.
  func handle(_ event: NSEvent) -> Bool {
    switch event.type {
    case .leftMouseDown:
      if event.clickCount > 2 { doubleClick?.cancel() }
      hasFired = false
      isPressed = true
    case .leftMouseUp:
      isPressed = false
      if event.clickCount == 2, !hasFired {
        let point = event.locationInWindow
        let work = DispatchWorkItem { [weak self] in _ = self?.request(point, "double click") }
        doubleClick = work
        DispatchQueue.main.asyncAfter(
          deadline: .now() + min(NSEvent.doubleClickInterval, 0.35), execute: work)
      }
    case .quickLook:
      // The gesture from System Settings, ready made.
      if isPressed { return fire(event.locationInWindow, "force click") }
      return request(event.locationInWindow, "three-finger tap")
    case .pressure:
      // A view that tracks the mouse itself, as Flutter's does, may get only the
      // pressure. Stage 2 is the second, deeper click.
      if event.stage == 2, usesForceClick { _ = fire(event.locationInWindow, "force click") }
    case .keyDown:
      let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
      let isShortcut = flags.contains([.control, .command]) && event.keyCode == 2
      guard isShortcut, let window else { return false }
      return request(window.mouseLocationOutsideOfEventStream, "shortcut")
    default: break
    }
    return false
  }

  private func fire(_ point: NSPoint, _ source: String) -> Bool {
    if hasFired { return true }
    hasFired = true
    return request(point, source)
  }

  /// False when force clicks are off in System Settings.
  private var usesForceClick: Bool {
    UserDefaults.standard.object(forKey: "com.apple.trackpad.forceClick") as? Bool ?? true
  }
}
