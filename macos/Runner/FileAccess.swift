import Cocoa
import UniformTypeIdentifiers

/// Access to the user's files from inside the sandbox. A file the user picked, dropped
/// or opened from Finder gets a bookmark, which opens it again after a restart.
final class FileAccess {
  /// Files in use, with the number of users of each.
  private var active: [String: (url: URL, count: Int)] = [:]

  /// What the core needs to remember a file, or nil if there is no access to it.
  func describe(_ url: URL) -> [String: Any]? {
    _ = url.startAccessingSecurityScopedResource()
    defer { url.stopAccessingSecurityScopedResource() }
    guard let data = bookmark(url) else { return nil }
    return ["path": url.path, "bookmark": data]
  }

  private func bookmark(_ url: URL) -> FlutterData? {
    // Not for reading only: a file can be moved to the Trash when the user asks.
    try? FlutterData(bytes: url.bookmarkData(options: [.withSecurityScope]))
  }

  /// Finds the file behind a bookmark and opens access to it until `release`.
  /// Follows moves and renames. Nil when the file is gone or its disk is away.
  func resolve(_ data: Data) -> [String: Any]? {
    var stale = false
    guard
      let url = try? URL(
        resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting],
        relativeTo: nil, bookmarkDataIsStale: &stale),
      url.startAccessingSecurityScopedResource()
    else { return nil }
    guard FileManager.default.isReadableFile(atPath: url.path), !isInTrash(url) else {
      url.stopAccessingSecurityScopedResource()
      return nil
    }
    active[url.path] = (url, (active[url.path]?.count ?? 0) + 1)
    var result: [String: Any] = ["path": url.path]
    if stale, let fresh = bookmark(url) { result["bookmark"] = fresh }
    return result
  }

  func release(_ path: String) {
    guard let entry = active[path] else { return }
    entry.url.stopAccessingSecurityScopedResource()
    active[path] = entry.count > 1 ? (entry.url, entry.count - 1) : nil
  }

  /// Moves the file behind a bookmark to the Trash. See `change` for the rest.
  func trash(
    _ data: Data, grants: [Data], for window: NSWindow?,
    _ done: @escaping ([String: Any]) -> Void
  ) {
    change(data, grants: grants, for: window, purpose: "to the Trash", done) { url in
      try FileManager.default.trashItem(at: url, resultingItemURL: nil)
      return [:]
    }
  }

  /// Moves the file behind a bookmark to `path`, where nothing may be yet. The app must
  /// have access to the folder of `path`. Answers with the new `bookmark` too.
  func move(
    _ data: Data, to path: String, grants: [Data], for window: NSWindow?,
    _ done: @escaping ([String: Any]) -> Void
  ) {
    let target = URL(fileURLWithPath: path)
    change(data, grants: grants, for: window, purpose: "to another folder", done) { [self] url in
      let files = FileManager.default
      let isNew = !files.fileExists(atPath: target.path)
      do {
        try files.moveItem(at: url, to: target)
      } catch {
        // Across disks a move copies first. A copy next to a file that stayed goes.
        if isNew, files.fileExists(atPath: url.path) { try? files.removeItem(at: target) }
        throw error
      }
      return bookmark(target).map { ["bookmark": $0] } ?? [:]
    }
  }

  /// Folders that may be written to until the app quits, by path.
  private var held: [String: URL] = [:]

  /// Sees to it that folders can be made and renamed in `path`. A bookmark from before the
  /// app could write does not allow that: then the user is asked, once, to open the
  /// folder. `grants` are the folders opened like this before. Answers as `change` does.
  func allowWriting(
    _ path: String, grants: [Data], for window: NSWindow?,
    _ done: @escaping ([String: Any]) -> Void
  ) {
    if canWrite(path) { return done(["status": "done"]) }
    for url in grants.compactMap(scoped) where path == url.path || path.hasPrefix(url.path + "/") {
      hold(url)
      if canWrite(path) { return done(["status": "done"]) }
    }
    guard let window, window.attachedSheet == nil else {
      return done(["status": "failed", "reason": "The folder cannot be written to."])
    }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.directoryURL = URL(fileURLWithPath: path)
    panel.prompt = "Allow"
    let name = URL(fileURLWithPath: path).lastPathComponent
    panel.message = "To keep folders and groups the same, allow access to “\(name)”."
    panel.beginSheetModal(for: window) { [self] answer in
      guard answer == .OK, let chosen = panel.url else { return done(["status": "cancelled"]) }
      guard path == chosen.path || path.hasPrefix(chosen.path + "/") else {
        return done(["status": "failed", "reason": "Another folder was chosen."])
      }
      let grant = try? chosen.bookmarkData(options: [.withSecurityScope])
      hold(grant.flatMap(scoped) ?? chosen)
      var result: [String: Any] = ["status": "done"]
      if !canWrite(path) {
        result = ["status": "failed", "reason": "The folder cannot be written to."]
      }
      if let grant { result["grant"] = FlutterData(bytes: grant) }
      done(result)
    }
  }

  private func hold(_ url: URL) {
    if held[url.path] == nil, url.startAccessingSecurityScopedResource() { held[url.path] = url }
  }

  /// Tried out, since the sandbox does not say beforehand.
  private func canWrite(_ path: String) -> Bool {
    let probe = URL(fileURLWithPath: path).appendingPathComponent(".landofbooks-\(UUID().uuidString)")
    do {
      try FileManager.default.createDirectory(at: probe, withIntermediateDirectories: false)
    } catch {
      return false
    }
    try? FileManager.default.removeItem(at: probe)
    return true
  }

  /// Does something that takes the file behind a bookmark away from its place. Bookmarks
  /// from before the app could write do not allow that: then the user is asked, once, to
  /// open a folder that holds the file. `grants` are the folders opened like this before.
  /// Answers with `status`: "done", "cancelled" or "failed", then with `reason`; a new
  /// folder comes back as `grant`, to be kept.
  private func change(
    _ data: Data, grants: [Data], for window: NSWindow?, purpose: String,
    _ done: @escaping ([String: Any]) -> Void,
    _ action: @escaping (URL) throws -> [String: Any]
  ) {
    guard let url = scoped(data) else {
      return done(["status": "failed", "reason": "The file was not found."])
    }
    let path = url.path
    // Through a folder that may be written to, if there is one, else by the file itself.
    let folder = grants.lazy.compactMap(scoped).first { path.hasPrefix($0.path + "/") }
    let first = attempt(path, inside: folder ?? url, action)
    guard let failure = first.error else { return done(first.result) }
    let code = (failure as NSError).code
    guard code == NSFileWriteNoPermissionError || code == NSFileReadNoPermissionError,
      let window, window.attachedSheet == nil
    else { return done(["status": "failed", "reason": failure.localizedDescription]) }

    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.directoryURL = url.deletingLastPathComponent()
    panel.prompt = "Allow"
    panel.message = "To move “\(url.lastPathComponent)” \(purpose), allow access to its folder."
    panel.beginSheetModal(for: window) { [self] answer in
      // The access comes with the URL: it has to be read from the panel.
      guard answer == .OK, let chosen = panel.url else { return done(["status": "cancelled"]) }
      guard path.hasPrefix(chosen.path + "/") else {
        return done([
          "status": "failed",
          "reason": "The folder “\(chosen.lastPathComponent)” does not contain the file.",
        ])
      }
      let grant = try? chosen.bookmarkData(options: [.withSecurityScope])
      // The sheet must be gone before the next one can come.
      DispatchQueue.main.async { [self] in
        let second = attempt(path, inside: grant.flatMap(scoped) ?? chosen, action)
        var result = second.result
        if let failure = second.error {
          result = ["status": "failed", "reason": failure.localizedDescription]
          NSLog("move of %@ failed: %@", path, failure as NSError)
        }
        if let grant { result["grant"] = FlutterData(bytes: grant) }
        done(result)
      }
    }
  }

  private func scoped(_ data: Data) -> URL? {
    var stale = false
    return try? URL(
      resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting],
      relativeTo: nil, bookmarkDataIsStale: &stale)
  }

  /// Runs `action` on the file at `path`, with the access of `scope` open.
  private func attempt(
    _ path: String, inside scope: URL, _ action: (URL) throws -> [String: Any]
  ) -> (result: [String: Any], error: Error?) {
    let isOpen = scope.startAccessingSecurityScopedResource()
    defer { if isOpen { scope.stopAccessingSecurityScopedResource() } }
    do {
      var result = try action(URL(fileURLWithPath: path))
      result["status"] = "done"
      return (result, nil)
    } catch {
      return ([:], error)
    }
  }

  private func isInTrash(_ url: URL) -> Bool {
    url.pathComponents.contains(".Trash") || url.pathComponents.contains(".Trashes")
  }

  private var folder: (url: URL, stream: FSEventStreamRef)?
  private var onChange: () -> Void = {}

  /// Keeps access to the folder behind a bookmark and calls `changed` when something
  /// happens in it or below. Ends the watch of the folder before. Nil when it is gone.
  func watch(_ data: Data, changed: @escaping () -> Void) -> [String: Any]? {
    unwatch()
    var stale = false
    guard
      let url = try? URL(
        resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting],
        relativeTo: nil, bookmarkDataIsStale: &stale),
      url.startAccessingSecurityScopedResource()
    else { return nil }
    onChange = changed
    var context = FSEventStreamContext(
      version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil,
      copyDescription: nil)
    let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
      Unmanaged<FileAccess>.fromOpaque(info!).takeUnretainedValue().onChange()
    }
    // Two seconds gather the events of a file that is still being copied.
    guard !isInTrash(url),
      let stream = FSEventStreamCreate(
        nil, callback, &context, [url.path] as CFArray,
        FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 2,
        FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot))
    else {
      url.stopAccessingSecurityScopedResource()
      return nil
    }
    FSEventStreamSetDispatchQueue(stream, .main)
    FSEventStreamStart(stream)
    folder = (url, stream)
    var result: [String: Any] = ["path": url.path]
    if stale, let fresh = bookmark(url) { result["bookmark"] = fresh }
    return result
  }

  func unwatch() {
    guard let (url, stream) = folder else { return }
    FSEventStreamStop(stream)
    FSEventStreamInvalidate(stream)
    FSEventStreamRelease(stream)
    url.stopAccessingSecurityScopedResource()
    folder = nil
  }

  func chooseFolder(for window: NSWindow?, _ done: @escaping (URL?) -> Void) {
    guard let window, window.attachedSheet == nil else { return done(nil) }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.prompt = "Choose"
    panel.message = "Books in this folder are added to the library by themselves."
    panel.beginSheetModal(for: window) { done($0 == .OK ? panel.url : nil) }
  }

  /// A sheet of the window. Does nothing while the window already has one.
  func choose(
    multiple: Bool, images: Bool, for window: NSWindow?, _ done: @escaping ([URL]) -> Void
  ) {
    guard let window, window.attachedSheet == nil else { return done([]) }
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = multiple
    let types =
      images
      ? ["jpg", "jpeg", "png", "gif", "webp", "bmp"] : ["pdf", "epub", "fb2", "djvu", "djv", "zip", "mobi", "azw3", "azw", "cbz", "cbr", "txt", "rtf", "doc"]
    panel.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) }
    panel.beginSheetModal(for: window) { done($0 == .OK ? panel.urls : []) }
  }
}
