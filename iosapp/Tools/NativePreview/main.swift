import SwiftUI
import AppKit
import FrontierUI

@main
@MainActor
struct NativePreview {
    static func main() {
        let args = CommandLine.arguments
        func option(_ name: String, fallback: String) -> String { guard let i = args.firstIndex(of: name), i + 1 < args.count else { return fallback }; return args[i + 1] }
        let width = Double(option("--width", fallback: "1100")) ?? 1100
        let height = Double(option("--height", fallback: "820")) ?? 820
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FA-NativePreview-" + UUID().uuidString)
        let model = AppModel(root: root, isolated: true, demo: args.contains("--demo"))
        if args.contains("--settings") { model.showSettings = true }
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: args.contains("--dark") ? .darkAqua : .aqua)
        let content = FrontierRootView(model: model, compactPreview: width < 700).environment(\.colorScheme, args.contains("--dark") ? .dark : .light)
        let host = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "FA shared native UI · macOS validation"; window.contentView = host; window.center(); window.makeKeyAndOrderFront(nil)
        if args.contains("--snapshot") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                let surface = window.attachedSheet?.contentView ?? host
                surface.layoutSubtreeIfNeeded()
                if let bitmap = surface.bitmapImageRepForCachingDisplay(in: surface.bounds) {
                    surface.cacheDisplay(in: surface.bounds, to: bitmap)
                    if let png = bitmap.representation(using: .png, properties: [:]) {
                        let path = option("--snapshot", fallback: "native-preview.png")
                        do { try png.write(to: URL(fileURLWithPath: path)); print("Saved native macOS view: \(path)") } catch { print(error.localizedDescription) }
                    }
                }
                try? FileManager.default.removeItem(at: root)
                // This isolated command-line preview must also exit with a sheet open.
                exit(0)
            }
        }
        app.run()
    }
}
