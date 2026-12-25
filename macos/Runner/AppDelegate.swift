import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// Set when the app runs already. This process only hands its files over and quits.
  private lazy var runningCopy = Self.findRunningCopy()
  private var handedOver: [URL] = []

  /// "Open with" from Finder, or files dropped on the Dock icon.
  override func application(_ application: NSApplication, open urls: [URL]) {
    let files = urls.filter(\.isFileURL)
    guard runningCopy == nil else {
      handedOver += files
      return
    }
    guard let window = mainFlutterWindow as? MainFlutterWindow else { return }
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.bridge.open(files)
  }

  /// Comes after the files the app was launched with.
  override func applicationDidFinishLaunching(_ notification: Notification) {
    guard let other = runningCopy else { return }
    mainFlutterWindow?.orderOut(nil)
    let configuration = NSWorkspace.OpenConfiguration()
    let quit: (NSRunningApplication?, Error?) -> Void = { _, _ in
      DispatchQueue.main.async { exit(0) }
    }
    if handedOver.isEmpty {
      NSWorkspace.shared.openApplication(
        at: other, configuration: configuration, completionHandler: quit)
    } else {
      NSWorkspace.shared.open(
        handedOver, withApplicationAt: other, configuration: configuration, completionHandler: quit)
    }
  }

  /// Where the copy that was here first lives. It may be another file than this one, as
  /// a build next to the installed app. Checks with their own library run beside it.
  private static func findRunningCopy() -> URL? {
    if CommandLine.arguments.contains(where: { $0.hasPrefix("--library=") }) { return nil }
    guard let id = Bundle.main.bundleIdentifier else { return nil }
    let me = NSRunningApplication.current
    let started = { (app: NSRunningApplication) in
      (app.launchDate ?? .distantPast, app.processIdentifier)
    }
    return NSRunningApplication.runningApplications(withBundleIdentifier: id)
      .filter { !$0.isTerminated && started($0) < started(me) }
      .min { started($0) < started($1) }?
      .bundleURL
  }
}
