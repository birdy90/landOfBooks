import Cocoa
import FlutterMacOS

// Not part of a release build.
#if DEV_TOOLS

/// Used only by the automatic run (`--auto`): real AppKit events and pictures of the
/// app's own window, so that the title bar and the menu are checked as the user has them.
enum DevTools {
  private static let isOn = CommandLine.arguments.contains("--auto")

  static func handle(
    _ method: String, _ args: [String: Any], _ window: NSWindow?, _ result: @escaping FlutterResult
  ) -> Bool {
    guard isOn, let window else { return false }
    switch method {
    case "dev.mouse":
      mouse(args, window)
    case "dev.key":
      key(args, window)
    case "dev.forceClick":
      result(forceClick(args, window))
      return true
    case "dev.resize":
      window.setFrameAutosaveName("")
      window.setContentSize(
        NSSize(width: args["width"] as? Double ?? 1080, height: args["height"] as? Double ?? 800))
    case "dev.slot":
      // macOS stops drawing a covered window, so runs go side by side and on top.
      window.setFrameAutosaveName("")
      window.level = .floating
      window.setContentSize(NSSize(width: 1080, height: 800))
      if let area = NSScreen.screens.first?.visibleFrame {
        let x = area.minX + CGFloat(args["index"] as? Int ?? 0) * 1090
        window.setFrameTopLeftPoint(NSPoint(x: x, y: area.maxY))
      }
    case "dev.usage":
      result(usage())
    case "dev.isLocked":
      let session = CGSessionCopyCurrentDictionary() as? [String: Any]
      result(session?["CGSSessionScreenIsLocked"] as? Bool ?? false)
      return true
    case "dev.state":
      let at = window.mouseLocationOutsideOfEventStream
      result(
        "active \(NSApp.isActive) key \(window.isKeyWindow) "
          + "mouse \(Int(at.x)),\(Int(window.frame.height - at.y))")
      return true
    case "dev.dragRegion":
      // What AppKit last told the window server about moving this window.
      if args["unshielded"] as? Bool == true {
        (window as? MainFlutterWindow)?.titleBarControls = []
        window.displayIfNeeded()
      }
      let name = Selector(("_lastDragRegionDataDescription"))
      let text = window.responds(to: name) ? window.perform(name)?.takeUnretainedValue() : nil
      result("\(text ?? "unknown" as NSString)")
      return true
    case "dev.scroll":
      scroll(args, window)
    case "dev.sheet":
      result(window.attachedSheet.map { String(describing: type(of: $0)) })
      if args["close"] as? Bool == true, let sheet = window.attachedSheet as? NSSavePanel {
        sheet.cancel(nil)
      }
      return true
    case "dev.fullScreen":
      window.level = .normal
      window.toggleFullScreen(nil)
    case "dev.retina":
      window.setFrameAutosaveName("")
      let screen = NSScreen.screens.first { $0.backingScaleFactor == 2 }
      if let area = screen?.visibleFrame {
        window.setFrameOrigin(
          NSPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
      }
      result(screen != nil)
      return true
    case "dev.frame":
      let f = window.frame
      result([f.minX, f.minY, f.width, f.height])
      return true
    case "dev.drop":
      let board = NSPasteboard(name: NSPasteboard.Name("landofbooks.dev"))
      board.clearContents()
      board.writeObjects((args["paths"] as? [String] ?? []).map { NSURL(fileURLWithPath: $0) })
      let info = FakeDrag(board)
      guard let target = window as? MainFlutterWindow else { return false }
      _ = target.draggingEntered(info)
      if args["hoverOnly"] as? Bool != true { _ = target.performDragOperation(info) }
    case "dev.shot":
      result(shot(window, args["path"] as? String ?? ""))
      return true
    default:
      return false
    }
    result(nil)
    return true
  }

  /// Memory as Activity Monitor shows it, in MB, and the processor time used, in ms.
  private static func usage() -> [Double] {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
      MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    var time = rusage()
    getrusage(RUSAGE_SELF, &time)
    let ms = { (t: timeval) in Double(t.tv_sec) * 1000 + Double(t.tv_usec) / 1000 }
    return [Double(info.phys_footprint) / 1_048_576, ms(time.ru_utime) + ms(time.ru_stime)]
  }

  private static func mouse(_ args: [String: Any], _ window: NSWindow) {
    let types: [String: NSEvent.EventType] = [
      "down": .leftMouseDown, "drag": .leftMouseDragged, "up": .leftMouseUp,
      "rightDown": .rightMouseDown, "rightUp": .rightMouseUp, "move": .mouseMoved,
    ]
    guard let type = types[args["type"] as? String ?? ""] else { return }
    let point = NSPoint(
      x: args["x"] as? Double ?? 0, y: window.frame.height - (args["y"] as? Double ?? 0))
    let event = NSEvent.mouseEvent(
      with: type, location: point, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
      context: nil, eventNumber: 0, clickCount: args["clicks"] as? Int ?? 1, pressure: 1)
    guard let event else { return }
    // Moves reach a view through its tracking areas, which only a real pointer enters.
    if type == .mouseMoved { return window.contentViewController!.mouseMoved(with: event) }
    NSApp.postEvent(event, atStart: false)
  }

  /// A mouse wheel, or two fingers on a trackpad: `phase` is began, changed or ended.
  private static func scroll(_ args: [String: Any], _ window: NSWindow) {
    let phases: [String: NSEvent.Phase] = ["began": .began, "changed": .changed, "ended": .ended]
    let event = FakeScroll(
      delta: CGPoint(x: args["dx"] as? Double ?? 0, y: args["dy"] as? Double ?? 0),
      phase: phases[args["phase"] as? String ?? ""] ?? [],
      flags: args["command"] as? Bool == true ? .command : [],
      at: NSPoint(
        x: args["x"] as? Double ?? 0, y: window.frame.height - (args["y"] as? Double ?? 0)),
      in: window)
    if event.modifierFlags.contains(.command) { return window.sendEvent(event) }
    window.contentViewController?.scrollWheel(with: event)
  }

  /// macOS cannot fake a trackpad press, but it can build events of the same types.
  private static func forceClick(_ args: [String: Any], _ window: NSWindow) -> Bool {
    let isQuickLook = args["route"] as? String == "quickLook"
    let type = isQuickLook ? NSEvent.EventType.quickLook : .pressure
    let y = window.frame.height - (args["y"] as? Double ?? 0)
    let point = NSPoint(x: args["x"] as? Double ?? 0, y: y)
    guard let window = window as? MainFlutterWindow else { return false }
    return window.bridge.gestures.handle(FakeGesture(type, point, window))
  }

  private static func key(_ args: [String: Any], _ window: NSWindow) {
    let names: [String: NSEvent.ModifierFlags] = [
      "command": .command, "control": .control, "shift": .shift, "option": .option,
    ]
    let flags = (args["flags"] as? [String] ?? []).compactMap { names[$0] }
    let text = args["text"] as? String ?? ""
    for type in [NSEvent.EventType.keyDown, .keyUp] {
      let event = NSEvent.keyEvent(
        with: type, location: .zero, modifierFlags: NSEvent.ModifierFlags(flags),
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false,
        keyCode: UInt16(args["code"] as? Int ?? 0))
      event.map { NSApp.postEvent($0, atStart: false) }
    }
  }

  /// An app may capture its own window without the screen recording permission. The
  /// function is hidden from new SDKs, so look it up by name.
  private static func shot(_ window: NSWindow, _ path: String) -> Bool {
    typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")
    else { return false }
    let capture = unsafeBitCast(symbol, to: Capture.self)
    let onlyThisWindow: UInt32 = 1 << 3
    let withoutShadow: UInt32 = 1 << 0
    guard
      let image = capture(.null, onlyThisWindow, UInt32(window.windowNumber), withoutShadow)?
        .takeRetainedValue(),
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { return false }
    return (try? png.write(to: URL(fileURLWithPath: path))) != nil
  }
}

private final class FakeScroll: NSEvent {
  private let delta: CGPoint
  private let fakePhase: NSEvent.Phase
  private let flags: NSEvent.ModifierFlags
  private let point: NSPoint
  private weak var target: NSWindow?
  private let time = ProcessInfo.processInfo.systemUptime

  init(
    delta: CGPoint, phase: NSEvent.Phase, flags: NSEvent.ModifierFlags, at point: NSPoint,
    in target: NSWindow
  ) {
    self.delta = delta
    fakePhase = phase
    self.flags = flags
    self.point = point
    self.target = target
    super.init()
  }

  required init?(coder: NSCoder) { nil }
  override var type: NSEvent.EventType { .scrollWheel }
  override var timestamp: TimeInterval { time }
  override var locationInWindow: NSPoint { point }
  override var window: NSWindow? { target }
  override var modifierFlags: NSEvent.ModifierFlags { flags }
  override var phase: NSEvent.Phase { fakePhase }
  override var momentumPhase: NSEvent.Phase { [] }
  override var isDirectionInvertedFromDevice: Bool { false }
  override var hasPreciseScrollingDeltas: Bool { true }
  override var scrollingDeltaX: CGFloat { delta.x }
  override var scrollingDeltaY: CGFloat { delta.y }
  override var deltaX: CGFloat { delta.x }
  override var deltaY: CGFloat { delta.y }
}

private final class FakeGesture: NSEvent {
  private let fakeType: NSEvent.EventType
  private let point: NSPoint
  private weak var target: NSWindow?

  init(_ type: NSEvent.EventType, _ point: NSPoint, _ target: NSWindow) {
    fakeType = type
    self.point = point
    self.target = target
    super.init()
  }

  required init?(coder: NSCoder) { nil }
  override var type: NSEvent.EventType { fakeType }
  override var locationInWindow: NSPoint { point }
  override var window: NSWindow? { target }
  override var stage: Int { 2 }
}

private final class FakeDrag: NSObject, NSDraggingInfo {
  let draggingPasteboard: NSPasteboard
  init(_ board: NSPasteboard) { draggingPasteboard = board }

  var draggingDestinationWindow: NSWindow? { nil }
  var draggingSourceOperationMask: NSDragOperation { .copy }
  var draggingLocation: NSPoint { .zero }
  var draggedImageLocation: NSPoint { .zero }
  var draggedImage: NSImage? { nil }
  var draggingSource: Any? { nil }
  var draggingSequenceNumber: Int { 0 }
  var draggingFormation: NSDraggingFormation = .default
  var animatesToDestination = false
  var numberOfValidItemsForDrop = 1
  var springLoadingHighlight: NSSpringLoadingHighlight { .none }
  func slideDraggedImage(to screenPoint: NSPoint) {}
  func enumerateDraggingItems(
    options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
    searchOptions: [NSPasteboard.ReadingOptionKey: Any],
    using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
  ) {}
  func resetSpringLoading() {}
}

#endif
