import AppKit

/// Builds the application menu bar.
///
/// This exists because a SwiftUI app built with SwiftPM — rather than an Xcode
/// app target — gets **no menu bar at all**. Without it there is no Quit item,
/// and ⌘Q does nothing: the keystroke is dispatched through the main menu's key
/// equivalents, so with no menu there is nothing to match. The same applies to
/// ⌘W, ⌘C/⌘V and the window commands, all of which users reasonably expect.
///
/// Titles are set on the *submenu*, not the item: AppKit reads the submenu's
/// title for the menu bar label.
public enum MainMenu {
    /// Selectors AppKit implements but does not expose in a public header.
    private enum Action {
        static let toggleFullScreen = #selector(NSWindow.toggleFullScreen(_:))
        static let performZoom = #selector(NSWindow.performZoom(_:))
        static let performMiniaturize = #selector(NSWindow.performMiniaturize(_:))
        static let performClose = #selector(NSWindow.performClose(_:))
        static let arrangeInFront = Selector(("arrangeInFront:"))
        static let orderFrontStandardAboutPanel =
            #selector(NSApplication.orderFrontStandardAboutPanel(_:))
        static let hide = #selector(NSApplication.hide(_:))
        static let hideOtherApplications =
            #selector(NSApplication.hideOtherApplications(_:))
        static let unhideAllApplications =
            #selector(NSApplication.unhideAllApplications(_:))
        static let terminate = #selector(NSApplication.terminate(_:))
        static let undo = Selector(("undo:"))
        static let redo = Selector(("redo:"))
        static let cut = #selector(NSText.cut(_:))
        static let copy = #selector(NSText.copy(_:))
        static let paste = #selector(NSText.paste(_:))
        static let selectAll = #selector(NSText.selectAll(_:))
    }

    /// Menu item tags the app toggles or targets at runtime.
    public enum Tag: Int {
        case toggleLeftSidebar = 1000
        case toggleRightSidebar = 1001
        case revealOutputs = 1002
        case stopRun = 1003
        case openSettings = 1004
    }

    /// Installs the menu bar. Call once, from `applicationDidFinishLaunching`.
    public static func install(applicationName: String = "FrontierAgent") {
        let mainMenu = NSMenu()
        mainMenu.addItem(applicationMenu(applicationName: applicationName))
        mainMenu.addItem(fileMenu())
        mainMenu.addItem(editMenu())
        mainMenu.addItem(viewMenu())
        mainMenu.addItem(windowMenu())
        NSApp.mainMenu = mainMenu
    }

    // MARK: - Menus

    private static func applicationMenu(applicationName: String) -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: applicationName)

        menu.addItem(
            withTitle: "About \(applicationName)",
            action: Action.orderFrontStandardAboutPanel,
            keyEquivalent: ""
        )
        menu.addItem(.separator())

        let settings = menu.addItem(
            withTitle: "Settings…", action: nil, keyEquivalent: ","
        )
        settings.tag = Tag.openSettings.rawValue

        menu.addItem(.separator())
        menu.addItem(withTitle: "Hide \(applicationName)",
                     action: Action.hide, keyEquivalent: "h")
        let hideOthers = menu.addItem(withTitle: "Hide Others",
                                     action: Action.hideOtherApplications,
                                     keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(withTitle: "Show All",
                     action: Action.unhideAllApplications, keyEquivalent: "")
        menu.addItem(.separator())

        // Requirement: ⌘Q quits. `terminate:` routes through
        // applicationShouldTerminate, which is where the child process is torn
        // down — so quitting cannot orphan a Python run.
        menu.addItem(withTitle: "Quit \(applicationName)",
                     action: Action.terminate, keyEquivalent: "q")

        item.submenu = menu
        return item
    }

    private static func fileMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "File")

        let reveal = menu.addItem(
            withTitle: "Reveal Outputs in Finder",
            action: nil,
            keyEquivalent: "r"
        )
        reveal.keyEquivalentModifierMask = [.command, .shift]
        reveal.tag = Tag.revealOutputs.rawValue

        menu.addItem(.separator())
        menu.addItem(withTitle: "Close Window",
                     action: Action.performClose, keyEquivalent: "w")

        item.submenu = menu
        return item
    }

    private static func editMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Edit")

        // Text editing in SwiftUI relies on these first-responder actions being
        // reachable as key equivalents; without an Edit menu, ⌘C/⌘V do nothing
        // in the composer.
        menu.addItem(withTitle: "Undo", action: Action.undo, keyEquivalent: "z")
        let redo = menu.addItem(withTitle: "Redo", action: Action.redo, keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())
        menu.addItem(withTitle: "Cut", action: Action.cut, keyEquivalent: "x")
        menu.addItem(withTitle: "Copy", action: Action.copy, keyEquivalent: "c")
        menu.addItem(withTitle: "Paste", action: Action.paste, keyEquivalent: "v")
        menu.addItem(withTitle: "Select All",
                     action: Action.selectAll, keyEquivalent: "a")

        item.submenu = menu
        return item
    }

    private static func viewMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "View")

        let left = menu.addItem(withTitle: "Toggle Sidebar", action: nil, keyEquivalent: "[")
        left.keyEquivalentModifierMask = [.command, .option]
        left.tag = Tag.toggleLeftSidebar.rawValue

        let right = menu.addItem(withTitle: "Toggle Inspector", action: nil, keyEquivalent: "]")
        right.keyEquivalentModifierMask = [.command, .option]
        right.tag = Tag.toggleRightSidebar.rawValue

        menu.addItem(.separator())

        // Text scaling. The window also zooms via the green button and
        // full-screen; this scales content independently, which is what a user
        // asking to "make it bigger" on a 4K display usually means.
        menu.addItem(withTitle: "Actual Size",
                     action: #selector(TextScaleResponder.resetTextScale(_:)),
                     keyEquivalent: "0")
        menu.addItem(withTitle: "Zoom In",
                     action: #selector(TextScaleResponder.increaseTextScale(_:)),
                     keyEquivalent: "+")
        menu.addItem(withTitle: "Zoom Out",
                     action: #selector(TextScaleResponder.decreaseTextScale(_:)),
                     keyEquivalent: "-")

        menu.addItem(.separator())
        let fullScreen = menu.addItem(withTitle: "Enter Full Screen",
                                     action: Action.toggleFullScreen,
                                     keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]

        item.submenu = menu
        return item
    }

    private static func windowMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Window")
        menu.addItem(withTitle: "Minimize",
                     action: Action.performMiniaturize, keyEquivalent: "m")
        menu.addItem(withTitle: "Zoom", action: Action.performZoom, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Bring All to Front",
                     action: Action.arrangeInFront, keyEquivalent: "")
        item.submenu = menu
        NSApp.windowsMenu = menu
        return item
    }
}

/// Declares the text-scaling selectors so `#selector` can resolve them.
///
/// The real implementations live on the app delegate, which forwards to the
/// model. This type is never instantiated — it exists purely to give the
/// compiler a signature to point at, which is safer than `Selector(("…"))`
/// string literals that fail silently when renamed.
///
/// `@MainActor` matches the delegate that conforms to it: these are menu actions,
/// dispatched on the main thread, and they mutate main-actor state.
@MainActor
@objc public protocol TextScaleResponder {
    @objc func resetTextScale(_ sender: Any?)
    @objc func increaseTextScale(_ sender: Any?)
    @objc func decreaseTextScale(_ sender: Any?)
}
