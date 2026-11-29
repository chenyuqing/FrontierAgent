import AppKit
import SwiftUI

/// Application delegate: menu installation, text scaling, and child-process
/// teardown on quit.
///
/// `@MainActor` because every method here touches AppKit or the model, both of
/// which are main-actor isolated. AppKit already calls these on the main thread;
/// the annotation makes that contract visible to the compiler instead of leaving
/// it as an assumption.
@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, TextScaleResponder {
    /// Set by the app before launch so menu actions and teardown can reach it.
    public weak var model: AppModel?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        MainMenu.install()
        wireMenuTargets()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Points the menu items that need the delegate at it.
    ///
    /// Items left with a nil target route to the first responder, which is right
    /// for `cut:`/`copy:` but wrong for app-level commands — those must reach the
    /// delegate regardless of which view has focus.
    private func wireMenuTargets() {
        let bindings: [(MainMenu.Tag, Selector)] = [
            (.toggleLeftSidebar, #selector(toggleLeftSidebar(_:))),
            (.toggleRightSidebar, #selector(toggleRightSidebar(_:))),
            (.revealOutputs, #selector(revealOutputs(_:))),
            (.openSettings, #selector(openSettings(_:))),
        ]
        for (tag, action) in bindings {
            guard let item = menuItem(tag: tag) else { continue }
            item.target = self
            item.action = action
        }
        for selector in [
            #selector(resetTextScale(_:)),
            #selector(increaseTextScale(_:)),
            #selector(decreaseTextScale(_:)),
        ] {
            menuItems(action: selector).forEach { $0.target = self }
        }
    }

    private func menuItem(tag: MainMenu.Tag) -> NSMenuItem? {
        NSApp.mainMenu?.items
            .compactMap { $0.submenu?.item(withTag: tag.rawValue) }
            .first
    }

    private func menuItems(action: Selector) -> [NSMenuItem] {
        (NSApp.mainMenu?.items ?? []).flatMap { top -> [NSMenuItem] in
            (top.submenu?.items ?? []).filter { $0.action == action }
        }
    }

    // MARK: - Quit

    /// The app has one window; closing it should quit rather than leave a
    /// process with no way back to its UI.
    public func applicationShouldTerminateAfterLastWindowClosed(
        _ application: NSApplication
    ) -> Bool { true }

    /// Tears the child down before the app exits.
    ///
    /// Without this, ⌘Q leaves an orphaned Python process holding the run
    /// directory and, in a container run, a live container. `terminate:` routes
    /// here, so this covers the menu item, the Dock's Quit, and ⌘Q alike.
    public func applicationWillTerminate(_ notification: Notification) {
        model?.shutDownForQuit()
    }

    // MARK: - Menu actions

    @objc private func toggleLeftSidebar(_ sender: Any?) {
        model?.toggleLeftSidebar()
    }

    @objc private func toggleRightSidebar(_ sender: Any?) {
        model?.toggleRightSidebar()
    }

    @objc private func revealOutputs(_ sender: Any?) {
        model?.revealOutputsInFinder()
    }

    @objc private func openSettings(_ sender: Any?) {
        NotificationCenter.default.post(name: .openSettings, object: nil)
    }

    @objc public func resetTextScale(_ sender: Any?) {
        model?.setTextScale(1.0)
    }

    @objc public func increaseTextScale(_ sender: Any?) {
        model?.adjustTextScale(by: 0.1)
    }

    @objc public func decreaseTextScale(_ sender: Any?) {
        model?.adjustTextScale(by: -0.1)
    }
}
