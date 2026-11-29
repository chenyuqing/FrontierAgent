import Foundation
import FrontierAgentCore

func runBrowserPreferencesTests(_ runner: TestRunner) {
    runner.suite("Browser preferences") { t in
        let name = "browser-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        t.test("fresh desktop prefers ego without an explicit path") { t in
            let preferences = BrowserPreferences(defaults: defaults)
            t.expectEqual(preferences.environmentOverlay["FRONTIER_AGENT_BROWSER"], "ego", "priority")
            t.expectNil(preferences.environmentOverlay["FRONTIER_AGENT_EGO_BROWSER_BIN"], "discovery")
        }
        t.test("custom launcher persists and expands home") { t in
            var preferences = BrowserPreferences(defaults: defaults)
            preferences.executablePath = " ~/.local/bin/ego-browser "
            preferences.save(to: defaults)
            let loaded = BrowserPreferences(defaults: defaults)
            t.expectEqual(loaded.environmentOverlay["FRONTIER_AGENT_EGO_BROWSER_BIN"],
                          NSHomeDirectory() + "/.local/bin/ego-browser", "expanded executable")
        }
        t.test("builtin mode does not send a browser executable") { t in
            var preferences = BrowserPreferences(defaults: defaults)
            preferences.prefersEgo = false
            preferences.save(to: defaults)
            let loaded = BrowserPreferences(defaults: defaults)
            t.expectEqual(loaded.environmentOverlay["FRONTIER_AGENT_BROWSER"], "builtin", "mode")
            t.expectNil(loaded.environmentOverlay["FRONTIER_AGENT_EGO_BROWSER_BIN"], "disabled path")
        }
    }
}
