import AppKit
import FrontierAgentCore
import SwiftUI

// Entry point. Written as a top-level `main.swift` rather than an `@main` struct
// because the app delegate must be constructed and handed the model *before*
// launch: `applicationDidFinishLaunching` is where the menu bar is installed, and
// a SwiftPM-built SwiftUI app has none until then.

@MainActor
private func launch() {
    // Headless verification path, before any window exists. See SmokeTest for why
    // the UI cannot be driven through the accessibility API.
    if let task = SmokeTest.requestedTask() {
        exit(SmokeTest.run(
            task: task,
            workingDirectory: SmokeTest.requestedWorkingDirectory()
        ))
    }

    let application = NSApplication.shared
    let model = AppModel()
    let delegate = AppDelegate()
    delegate.model = model

    application.delegate = delegate
    // .regular puts the app in the Dock with a menu bar. Without it a SwiftPM
    // executable launches as an accessory: no Dock icon, no menu, no ⌘Q.
    application.setActivationPolicy(.regular)

    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1_140, height: 720),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered,
        defer: false
    )
    window.title = "FrontierAgent"
    window.titlebarAppearsTransparent = false
    window.minSize = NSSize(width: 900, height: 560)
    window.contentView = NSHostingView(rootView: RootView(model: model))
    window.center()
    window.setFrameAutosaveName("MainWindow")
    window.makeKeyAndOrderFront(nil)

    application.run()
}

launch()
