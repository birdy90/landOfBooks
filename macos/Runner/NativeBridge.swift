import Cocoa
import FlutterMacOS

typealias FlutterData = FlutterStandardTypedData

/// The channel between Flutter and AppKit. Positions are in Flutter's logical
/// pixels with the origin at the top left of the view.
final class NativeBridge {
  private weak var window: MainFlutterWindow?
  private let view: NSView
  private let channel: FlutterMethodChannel
  private let files = FileAccess()
  private var menu: MainMenu!
  private(set) var gestures: LookUpGestures!
  private var frameClock: FrameClock?
  private var isReady = false
  /// Files that arrived before Flutter could take them.
  private var waiting: [URL] = []

  init(window: MainFlutterWindow, controller: FlutterViewController) {
    self.window = window
    view = controller.view
    channel = FlutterMethodChannel(
      name: "landofbooks/native", binaryMessenger: controller.engine.binaryMessenger)
    menu = MainMenu { [channel] in channel.invokeMethod("command", arguments: $0) }
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil,
      queue: .main
    ) { [channel] _ in
      channel.invokeMethod(
        "motion", arguments: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }
    gestures = LookUpGestures(window: window) { [weak self] point, source in
      self?.requestLookUp(at: point, source: source) ?? false
    }
  }

  // MARK: To Flutter

  /// Ask Flutter which word is under a point given in window coordinates.
  private func requestLookUp(at point: NSPoint, source: String) -> Bool {
    let local = view.convert(point, from: nil)
    guard view.bounds.contains(local), window?.attachedSheet == nil else { return false }
    let p = flip(local)
    channel.invokeMethod("lookUpAt", arguments: ["x": p.x, "y": p.y, "source": source])
    return true
  }

  func open(_ urls: [URL]) {
    guard isReady else {
      waiting += urls
      return
    }
    guard !urls.isEmpty else { return }
    // A file without access is reported by its name.
    let list = urls.map { files.describe($0) ?? ["path": $0.path] }
    channel.invokeMethod("openFiles", arguments: list)
  }

  /// Wheel up zooms in, as in online maps.
  func sendZoom(_ event: NSEvent) {
    guard event.momentumPhase.isEmpty, event.scrollingDeltaY != 0 else { return }
    let lines = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
    let sign = event.isDirectionInvertedFromDevice ? 1.0 : -1.0
    let p = flip(view.convert(event.locationInWindow, from: nil))
    channel.invokeMethod(
      "zoom", arguments: ["x": p.x, "y": p.y, "by": event.scrollingDeltaY * lines * sign])
  }

  func sendDropHover(_ over: Bool) { channel.invokeMethod("dropHover", arguments: over) }

  func sendTitleBar(_ metrics: [String: Double]?) {
    channel.invokeMethod("titleBar", arguments: metrics ?? window?.titleBarMetrics)
  }

  // MARK: From Flutter

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "start":
      result([
        "support": supportDirectory() as Any, "titleBar": window?.titleBarMetrics as Any,
        "isMotionReduced": NSWorkspace.shared.accessibilityDisplayShouldReduceMotion])
    case "firstFrame":
      reveal(result)
    case "ready":
      isReady = true
      result(nil)
      open(waiting)
      waiting = []
    case "showDefinition":
      showDefinition(args)
      result(nil)
    case "chooseFiles":
      files.choose(
        multiple: args["multiple"] as? Bool ?? true, images: args["images"] as? Bool ?? false,
        for: window
      ) { [files] urls in
        result(urls.map { files.describe($0) ?? ["path": $0.path] })
      }
    case "chooseFolder":
      files.chooseFolder(for: window) { [files] url in result(url.flatMap { files.describe($0) }) }
    case "watchFolder":
      result(
        (args["bookmark"] as? FlutterData).flatMap { data in
          files.watch(data.data) { [channel] in
            channel.invokeMethod("folderChanged", arguments: nil)
          }
        })
    case "unwatchFolder":
      files.unwatch()
      result(nil)
    case "describe":
      result(files.describe(URL(fileURLWithPath: args["path"] as? String ?? "")))
    case "resolve":
      result((args["bookmark"] as? FlutterData).flatMap { files.resolve($0.data) })
    case "release":
      files.release(args["path"] as? String ?? "")
      result(nil)
    case "revealInFinder":
      let url = URL(fileURLWithPath: args["path"] as? String ?? "")
      NSWorkspace.shared.activateFileViewerSelecting([url])
      result(nil)
    case "trash":
      guard let data = args["bookmark"] as? FlutterData else {
        return result(["status": "failed", "reason": "The file is not known."])
      }
      let grants = (args["grants"] as? [FlutterData] ?? []).map(\.data)
      files.trash(data.data, grants: grants, for: window) { result($0) }
    case "allowWriting":
      files.allowWriting(
        args["path"] as? String ?? "",
        grants: (args["grants"] as? [FlutterData])?.map(\.data) ?? [], for: window
      ) { result($0) }
    case "move":
      guard let data = args["bookmark"] as? FlutterData, let to = args["to"] as? String else {
        return result(["status": "failed", "reason": "The file is not known."])
      }
      let grants = (args["grants"] as? [FlutterData] ?? []).map(\.data)
      files.move(data.data, to: to, grants: grants, for: window) { result($0) }
    case "fontFamilies":
      // Names with a dot are the system's own, which cannot be asked for by name.
      result(
        NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }.sorted())
    case "openFolder":
      let path = args["path"] as? String ?? ""
      NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true))
      result(nil)
    case "openLink":
      // Only what a browser or a mail app can open.
      if let url = URL(string: args["url"] as? String ?? ""),
        ["http", "https", "mailto"].contains(url.scheme?.lowercased())
      {
        NSWorkspace.shared.open(url)
      }
      result(nil)
    case "popUpMenu":
      let point = NSPoint(x: args["x"] as? Double ?? 0, y: args["y"] as? Double ?? 0)
      let titles = args["titles"] as? [String] ?? []
      let checked = Set(args["checked"] as? [Int] ?? [])
      // Let Flutter finish the click before the menu blocks the main thread.
      DispatchQueue.main.async { [self] in
        result(PopUpMenu.show(titles, checked: checked, at: flip(point), in: view))
      }
    case "menuState":
      menu.enabled = Set(args["enabled"] as? [String] ?? [])
      menu.checked = Set(args["checked"] as? [String] ?? [])
      result(nil)
    case "titleBarControls":
      let edges = args["spans"] as? [Double] ?? []
      window?.titleBarControls = stride(from: 0, to: edges.count - 1, by: 2).map {
        CGFloat(edges[$0])...CGFloat(max(edges[$0], edges[$0 + 1]))
      }
      result(nil)
    case "appearance":
      // Nil follows the system.
      let name: [String: NSAppearance.Name] = ["light": .aqua, "dark": .darkAqua]
      NSApp.appearance = name[args["name"] as? String ?? ""].flatMap(NSAppearance.init(named:))
      result(nil)
    case "background":
      let argb = args["color"] as? Int ?? 0xFFFF_FFFF
      let part = { (shift: Int) in CGFloat(argb >> shift & 0xFF) / 255 }
      window?.backgroundColor = NSColor(
        srgbRed: part(16), green: part(8), blue: part(0), alpha: 1)
      result(nil)
    case "closeWindow":
      window?.performClose(nil)
      result(nil)
    default:
      #if DEV_TOOLS
        if DevTools.handle(call.method, args, window, result) { return }
      #endif
      result(FlutterMethodNotImplemented)
    }
  }

  private func flip(_ p: NSPoint) -> NSPoint {
    view.isFlipped ? p : NSPoint(x: p.x, y: view.bounds.height - p.y)
  }

  /// Show the window and report how long the launch took, in milliseconds.
  private func reveal(_ result: @escaping FlutterResult) {
    window?.alphaValue = 1
    CATransaction.flush()
    let ready = sinceLaunch()
    frameClock = FrameClock(view: view) { [weak self] shownIn in
      result(["ready": ready, "shown": sinceLaunch() + shownIn])
      self?.frameClock = nil
    }
  }

  private func showDefinition(_ args: [String: Any]) {
    guard let text = args["text"] as? String,
      let x = args["x"] as? Double, let baseline = args["baseline"] as? Double
    else { return }
    let size = args["size"] as? Double ?? 16
    let string = NSAttributedString(
      string: text, attributes: [.font: NSFont.systemFont(ofSize: size)])
    view.showDefinition(for: string, at: flip(NSPoint(x: x, y: baseline)))
  }

  /// Application Support inside the sandbox container.
  private func supportDirectory() -> String? {
    let id = Bundle.main.bundleIdentifier ?? "landofbooks"
    guard
      let url = try? FileManager.default.url(
        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
      ).appendingPathComponent(id)
    else { return nil }
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.path
  }
}

/// Milliseconds since the kernel started this process.
func sinceLaunch() -> Double {
  var info = kinfo_proc()
  var size = MemoryLayout<kinfo_proc>.stride
  var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
  sysctl(&mib, 4, &info, &size, nil, 0)
  let start = info.kp_proc.p_starttime
  var now = timeval()
  gettimeofday(&now, nil)
  return Double(now.tv_sec - start.tv_sec) * 1000 + Double(now.tv_usec - start.tv_usec) / 1000
}

/// Waits for the next display refresh. The callback gets the time left until the
/// frame reaches the screen, in milliseconds.
private final class FrameClock: NSObject {
  private let done: (Double) -> Void
  private var link: AnyObject?

  init(view: NSView, done: @escaping (Double) -> Void) {
    self.done = done
    super.init()
    if #available(macOS 14.0, *) {
      let link = view.displayLink(target: self, selector: #selector(tick(_:)))
      link.add(to: .main, forMode: .common)
      self.link = link
    } else {
      DispatchQueue.main.async { done(0) }
    }
  }

  @available(macOS 14.0, *)
  @objc private func tick(_ link: CADisplayLink) {
    link.invalidate()
    done((link.targetTimestamp - CACurrentMediaTime()) * 1000)
  }
}
