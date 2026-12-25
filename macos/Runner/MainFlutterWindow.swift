import Cocoa
import FlutterMacOS

/// The only window. Flutter draws the title bar, so tabs sit next to the traffic
/// lights; empty title bar space still belongs to AppKit, which moves and zooms.
class MainFlutterWindow: NSWindow {
  private(set) var bridge: NativeBridge!
  private var controller: FlutterViewController!

  /// The parts of the title bar where Flutter has something to click.
  var titleBarControls: [ClosedRange<CGFloat>] = [] { didSet { placeTitleBarShields() } }
  private var titleBarShields: [TitleBarShield] = []
  private var flutterHasMouse = false
  /// The second click of a double click on the title bar is handled here as a whole.
  private var swallowsMouseUp = false

  override func awakeFromNib() {
    controller = FlutterViewController()
    contentViewController = controller
    styleMask.insert(.fullSizeContentView)
    titlebarAppearsTransparent = true
    titleVisibility = .hidden
    // An empty toolbar gives the title bar its height and centers the traffic lights.
    toolbar = NSToolbar()
    toolbarStyle = .unifiedCompact
    titlebarSeparatorStyle = .none
    setContentSize(NSSize(width: 1080, height: 800))
    minSize = NSSize(width: 560, height: 420)
    center()
    setFrameAutosaveName("main")

    // Flutter renders only into an ordered-in window, so keep it transparent
    // instead of hidden until the first frame is ready.
    alphaValue = 0
    RegisterGeneratedPlugins(registry: controller)
    bridge = NativeBridge(window: self, controller: controller)
    registerForDraggedTypes([.fileURL])
    let center = NotificationCenter.default
    for name in [
      NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification,
      NSWindow.didExitFullScreenNotification,
    ] {
      center.addObserver(self, selector: #selector(fullScreenChanges(_:)), name: name, object: self)
    }
    super.awakeFromNib()
  }

  /// Height of the title bar and the space the traffic lights take.
  var titleBarMetrics: [String: Double] {
    let isFull = styleMask.contains(.fullScreen)
    let zoom = standardWindowButton(.zoomButton)
    let lights = zoom.map { $0.convert($0.bounds, to: nil).maxX } ?? 70
    return [
      "height": isFull ? 38 : Double(frame.height - contentLayoutRect.height),
      "lights": isFull ? 0 : Double(lights),
    ]
  }

  /// Kept while in full screen, when the window cannot tell them.
  private var windowedMetrics: [String: Double]?

  @objc private func fullScreenChanges(_ note: Notification) {
    let entering = note.name == NSWindow.willEnterFullScreenNotification
    if entering { windowedMetrics = titleBarMetrics }
    // In full screen the toolbar would cover the tabs.
    toolbar?.isVisible = !entering
    bridge.sendTitleBar(entering ? ["height": 38, "lights": 0] : windowedMetrics)
  }

  /// Flutter answers keys asynchronously and loses some shortcuts on the way back to the
  /// menu, so the menu gets the first look.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let isShortcut = !event.modifierFlags.isDisjoint(with: [.command, .control])
    if isShortcut, NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return true }
    return super.performKeyEquivalent(with: event)
  }

  /// Clicks in the title bar never reach the content view, so hand the ones on tabs
  /// and buttons to Flutter, up to the end of the drag.
  override func sendEvent(_ event: NSEvent) {
    // The sheet takes care of clicks on the window behind it.
    if attachedSheet != nil { return super.sendEvent(event) }
    switch event.type {
    case .leftMouseDown, .rightMouseDown, .otherMouseDown:
      flutterHasMouse = false
      swallowsMouseUp = false
      if isOnResizeEdge(event.locationInWindow) { return super.sendEvent(event) }
      if isOnTitleBarControl(event.locationInWindow) {
        flutterHasMouse = true
        if !isKeyWindow { makeKeyAndOrderFront(nil) }
        forward(event)
        return
      }
      if event.type == .leftMouseDown, isOnEmptyTitleBar(event.locationInWindow) {
        if event.clickCount == 2 {
          // AppKit zooms on the mouse up too, which would undo this one at once.
          swallowsMouseUp = true
          titleBarDoubleClick()
        } else {
          performDrag(with: event)
        }
        return
      }
    case .leftMouseDragged, .leftMouseUp, .rightMouseDragged, .rightMouseUp, .otherMouseDragged,
      .otherMouseUp:
      if swallowsMouseUp, event.type == .leftMouseUp || event.type == .leftMouseDragged {
        if event.type == .leftMouseUp { swallowsMouseUp = false }
        return
      }
      if flutterHasMouse {
        forward(event)
        return
      }
    case .scrollWheel where event.modifierFlags.contains(.command):
      // The event knows about the key, Flutter may not.
      bridge.sendZoom(event)
      return
    default: break
    }
    super.sendEvent(event)
  }

  /// Where AppKit resizes the window: along the edges, and more generously at the corners,
  /// which are round. Nothing of ours may take clicks there.
  private func isOnResizeEdge(_ p: NSPoint) -> Bool {
    guard styleMask.contains(.resizable), !styleMask.contains(.fullScreen) else { return false }
    let x = min(p.x, frame.width - p.x), y = min(p.y, frame.height - p.y)
    let edge = Self.resizeEdge, corner = Self.resizeCorner
    return x < edge || y < edge || (x < corner && y < corner)
  }

  static let resizeEdge: CGFloat = 5
  private static let resizeCorner: CGFloat = 18

  private func isOnTitleBarControl(_ p: NSPoint) -> Bool {
    !styleMask.contains(.fullScreen) && p.y > contentLayoutRect.maxY && p.y < frame.height
      && titleBarControls.contains { $0.contains(p.x) }
  }

  /// The Flutter view lies under the title bar and swallows clicks there, so moving
  /// and zooming need a hand.
  private func isOnEmptyTitleBar(_ p: NSPoint) -> Bool {
    let lights = standardWindowButton(.zoomButton).map { $0.convert($0.bounds, to: nil).maxX } ?? 0
    return !styleMask.contains(.fullScreen) && p.y > contentLayoutRect.maxY
      && p.x > lights + 6
  }

  /// Does what the user chose in System Settings.
  private func titleBarDoubleClick() {
    switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
    case "Minimize": performMiniaturize(nil)
    case "None": break
    default: performZoom(nil)
    }
  }

  private func placeTitleBarShields() {
    guard let bar = standardWindowButton(.closeButton)?.superview else { return }
    while titleBarShields.count < titleBarControls.count { titleBarShields.append(TitleBarShield()) }
    for (i, shield) in titleBarShields.enumerated() {
      guard i < titleBarControls.count else {
        shield.removeFromSuperview()
        continue
      }
      if shield.superview !== bar { bar.addSubview(shield) }
      let span = titleBarControls[i]
      let area = NSRect(
        x: span.lowerBound, y: contentLayoutRect.maxY, width: span.upperBound - span.lowerBound,
        height: max(frame.height - contentLayoutRect.maxY - Self.resizeEdge, 0))
      shield.frame = bar.convert(area, from: nil)
    }
  }

  override func setFrame(_ frameRect: NSRect, display flag: Bool) {
    super.setFrame(frameRect, display: flag)
    placeTitleBarShields()
  }

  private func forward(_ event: NSEvent) {
    switch event.type {
    case .leftMouseDown: controller.mouseDown(with: event)
    case .leftMouseDragged: controller.mouseDragged(with: event)
    case .leftMouseUp: controller.mouseUp(with: event)
    case .rightMouseDown: controller.rightMouseDown(with: event)
    case .rightMouseDragged: controller.rightMouseDragged(with: event)
    case .rightMouseUp: controller.rightMouseUp(with: event)
    case .otherMouseDown: controller.otherMouseDown(with: event)
    case .otherMouseDragged: controller.otherMouseDragged(with: event)
    default: controller.otherMouseUp(with: event)
    }
  }

  /// The end of the responder chain for the Look Up gesture, if it was not caught
  /// before it was sent to a view.
  override func quickLook(with event: NSEvent) {
    if !bridge.gestures.handle(event) { super.quickLook(with: event) }
  }
}

/// The window server moves a window by its title bar before the app hears of the mouse.
/// This invisible view lies over the tabs and buttons and takes that area out.
private final class TitleBarShield: NSView {
  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func isAccessibilityElement() -> Bool { false }

  override func updateTrackingAreas() {
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(
      NSTrackingArea(
        rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    super.updateTrackingAreas()
  }

  // A second lock: with the pointer here the window cannot be moved at all.
  override func mouseEntered(with event: NSEvent) { window?.isMovable = false }
  override func mouseExited(with event: NSEvent) { window?.isMovable = true }
}

// MARK: - Files dropped on the window

extension MainFlutterWindow {
  private func files(_ info: NSDraggingInfo) -> [URL] {
    let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
    return info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options)
      as? [URL] ?? []
  }

  @objc func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation {
    guard !files(info).isEmpty else { return [] }
    bridge.sendDropHover(true)
    return .copy
  }

  @objc func draggingExited(_ info: NSDraggingInfo?) { bridge.sendDropHover(false) }

  @objc func performDragOperation(_ info: NSDraggingInfo) -> Bool {
    bridge.sendDropHover(false)
    let urls = files(info)
    bridge.open(urls)
    return !urls.isEmpty
  }
}
