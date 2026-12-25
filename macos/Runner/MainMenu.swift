import Cocoa

/// The menu bar. Commands that concern books go to Flutter by name.
final class MainMenu: NSObject, NSMenuItemValidation {
  private let send: (String) -> Void
  /// Set by Flutter: names of commands that make sense now, and of checked options.
  var enabled: Set<String> = []
  var checked: Set<String> = []

  init(send: @escaping (String) -> Void) {
    self.send = send
    super.init()
    let name = "LandOfBooks"
    let bar = NSMenu()

    let app = add("", to: bar)
    app.addItem(
      withTitle: "About \(name)",
      action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
    app.addItem(.separator())
    command("Settings…", "settings", ",", in: app)
    app.addItem(.separator())
    let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
    services.submenu = NSMenu()
    app.addItem(services)
    app.addItem(.separator())
    app.addItem(
      withTitle: "Hide \(name)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    app.addItem(
      withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)),
      keyEquivalent: "h"
    ).keyEquivalentModifierMask = [.command, .option]
    app.addItem(
      withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)),
      keyEquivalent: "")
    app.addItem(.separator())
    app.addItem(
      withTitle: "Quit \(name)", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")

    let file = add("File", to: bar)
    command("Open…", "open", "o", in: file)
    file.addItem(.separator())
    command("Close Tab", "closeTab", "w", in: file)
    file.addItem(
      withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)),
      keyEquivalent: "W")

    let edit = add("Edit", to: bar)
    command("Copy", "copy", "c", in: edit)
    edit.addItem(.separator())
    command("Find…", "find", "f", in: edit)

    let view = add("View", to: bar)
    command("Next Page", "nextPage", "\u{F703}", [], in: view)
    command("Previous Page", "previousPage", "\u{F702}", [], in: view)
    view.addItem(.separator())
    command("Zoom In", "zoomIn", "+", in: view)
    // The same key without Shift.
    let plain = command("Zoom In", "zoomIn", "=", in: view)
    plain.isHidden = true
    plain.allowsKeyEquivalentWhenHidden = true
    command("Zoom Out", "zoomOut", "-", in: view)
    command("Reset Zoom", "zoomReset", "0", in: view)
    view.addItem(.separator())
    command("Back", "goBack", "[", in: view)
    command("Add Bookmark", "bookmark", "d", in: view)
    command("Add Note", "addNote", "n", [.command, .shift], in: view)
    command("Bookmarks and Notes", "marks", "", in: view)
    command("Contents", "contents", "s", [.command, .control], in: view)
    command("Pages by Window Width", "pagesAuto", "", in: view)
    command("One Page", "pagesOne", "", in: view)
    command("Two Pages", "pagesTwo", "", in: view)
    command("Continuous Scroll", "scroll", "", in: view)
    command("First Page Alone", "coverAlone", "", in: view)
    view.addItem(.separator())
    command("Book Styles", "bookStyles", "", in: view)
    command("Hyphenation", "hyphens", "", in: view)
    view.addItem(.separator())
    let look = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
    look.submenu = NSMenu(title: "Appearance")
    view.addItem(look)
    command("System", "themeSystem", "", in: look.submenu!)
    command("Light", "themeLight", "", in: look.submenu!)
    command("Dark", "themeDark", "", in: look.submenu!)
    view.addItem(.separator())
    view.addItem(
      withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)),
      keyEquivalent: "f"
    ).keyEquivalentModifierMask = [.command, .control]

    let window = add("Window", to: bar)
    window.addItem(
      withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)),
      keyEquivalent: "m")
    window.addItem(
      withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
    window.addItem(.separator())
    command("Show Next Tab", "nextTab", "\t", [.control], in: window)
    command("Show Previous Tab", "previousTab", "\u{19}", [.control, .shift], in: window)
    command("Home", "tab1", "1", in: window)
    for i in 2...8 { command("Tab \(i)", "tab\(i)", "\(i)", in: window).isHidden = true }
    command("Last Tab", "tab9", "9", in: window)
    window.items.filter(\.isHidden).forEach { $0.allowsKeyEquivalentWhenHidden = true }

    NSApp.mainMenu = bar
    NSApp.servicesMenu = services.submenu
    NSApp.windowsMenu = window
  }

  private func add(_ title: String, to bar: NSMenu) -> NSMenu {
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    item.submenu = NSMenu(title: title)
    bar.addItem(item)
    return item.submenu!
  }

  @discardableResult
  private func command(
    _ title: String, _ name: String, _ key: String,
    _ flags: NSEvent.ModifierFlags = [.command], in menu: NSMenu
  ) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: key)
    item.keyEquivalentModifierMask = flags
    item.target = self
    item.representedObject = name
    menu.addItem(item)
    return item
  }

  @objc private func run(_ item: NSMenuItem) {
    (item.representedObject as? String).map(send)
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    guard let name = item.representedObject as? String else { return true }
    item.state = checked.contains(name) ? .on : .off
    return enabled.contains(name)
  }
}

/// A context menu that returns the index of the chosen item.
final class PopUpMenu: NSObject {
  private var chosen: Int?

  static func show(_ titles: [String], checked: Set<Int>, at point: NSPoint, in view: NSView) -> Int? {
    let target = PopUpMenu()
    let menu = NSMenu()
    for (i, title) in titles.enumerated() {
      if title == "-" {
        menu.addItem(.separator())
        continue
      }
      let item = NSMenuItem(title: title, action: #selector(pick(_:)), keyEquivalent: "")
      item.target = target
      item.tag = i
      item.state = checked.contains(i) ? .on : .off
      menu.addItem(item)
    }
    menu.popUp(positioning: nil, at: point, in: view)
    return target.chosen
  }

  @objc private func pick(_ item: NSMenuItem) { chosen = item.tag }
}
