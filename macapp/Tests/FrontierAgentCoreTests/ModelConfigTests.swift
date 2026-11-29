import FrontierAgentCore
import Foundation

/// Provider config: the environment overlay handed to the child process, and
/// persistence.
///
/// The load-bearing case is the partial config — an empty field must be omitted
/// from the overlay rather than exported as a blank, because a blank
/// `OPENAI_API_KEY` shadows the checkout's `.env` value with nothing and turns a
/// half-filled form into an auth failure at the endpoint.
func runModelConfigTests(_ runner: TestRunner) {
    runner.suite("ModelProvider") { t in
        t.test("the repository default overrides nothing") { t in
            // It must stay inert so a fresh install behaves exactly like the CLI.
            let overlay = ModelProvider.repositoryDefault
                .environmentOverlay(modelID: "anything")
            t.expect(overlay.isEmpty, "overlay should be empty")
            t.expect(ModelProvider.repositoryDefault.isRepositoryDefault, "flagged")
        }

        t.test("a custom provider carries endpoint, key, model, and protocol") { t in
            let provider = ModelProvider(
                name: "Zhipu",
                baseURL: "https://open.bigmodel.cn/api/paas/v4",
                apiKey: "sk-test-key",
                wireProtocol: .openai
            )
            let overlay = provider.environmentOverlay(modelID: "glm-4-plus")

            t.expectEqual(
                overlay["OPENAI_BASE_URL"],
                "https://open.bigmodel.cn/api/paas/v4",
                "base URL"
            )
            t.expectEqual(overlay["OPENAI_API_KEY"], "sk-test-key", "key")
            t.expectEqual(overlay["OPENAI_MODEL"], "glm-4-plus", "model")
            t.expectEqual(overlay["OPENAI_PROTOCOL"], "chat_completions", "protocol")
        }

        t.test("the anthropic protocol is passed through verbatim") { t in
            let provider = ModelProvider(
                name: "Anthropic",
                baseURL: "https://api.anthropic.com",
                apiKey: "sk-ant-test",
                wireProtocol: .anthropic
            )
            let overlay = provider.environmentOverlay(modelID: "claude-sonnet-4")
            t.expectEqual(overlay["OPENAI_PROTOCOL"], "anthropic", "protocol")
        }

        t.test("empty fields are omitted rather than sent as blanks") { t in
            // A blank OPENAI_API_KEY would shadow the .env value with nothing,
            // turning a partial config into an auth failure at the endpoint.
            let provider = ModelProvider(
                name: "Partial", baseURL: "", apiKey: "", wireProtocol: .openai
            )
            let overlay = provider.environmentOverlay(modelID: "")
            t.expectNil(overlay["OPENAI_BASE_URL"], "base URL")
            t.expectNil(overlay["OPENAI_API_KEY"], "key")
            t.expectNil(overlay["OPENAI_MODEL"], "model")
        }

        t.test("the selected model's token limits reach the child") { t in
            let entry = ProviderModel(modelID: "small-model", contextWindow: 8192, maxTokens: 1024)
            let provider = ModelProvider(name: "Local", baseURL: "http://localhost:8000/v1",
                                         wireProtocol: .openai, models: [entry])
            let overlay = provider.environmentOverlay(model: entry)
            t.expectEqual(overlay["OPENAI_CONTEXT_WINDOW"], "8192", "context window")
            t.expectEqual(overlay["OPENAI_MAX_TOKENS"], "1024", "output limit")
            t.expectEqual(overlay["OPENAI_MODEL"], "small-model", "selected model")
        }

        t.test("an unspecified output limit inherits runtime config") { t in
            let provider = ModelProvider(name: "Local", baseURL: "http://localhost:8000/v1",
                                         wireProtocol: .responses)
            let overlay = provider.environmentOverlay(model: .init(modelID: "reasoner"))
            t.expectNil(overlay["OPENAI_MAX_TOKENS"], "output limit")
            t.expectEqual(overlay["OPENAI_PROTOCOL"], "responses", "protocol")
            t.expect(ModelProvider.repositoryDefault.environmentOverlay(
                model: .init(modelID: "ignored", contextWindow: 8192, maxTokens: 1024)
            ).isEmpty, "repository default keeps all runtime settings")
        }

        t.test("a model defaults its display name to its id") { t in
            let model = ProviderModel(modelID: "glm-4-plus")
            t.expectEqual(model.displayName, "glm-4-plus", "falls back to the id")
        }

        t.test("a model defaults to a 256K context window") { t in
            // Must track apodex/profiles/react.yaml's OPENAI_CONTEXT_WINDOW
            // default. A smaller value here compacts earlier than the runtime
            // would, silently discarding usable history.
            t.expectEqual(
                ProviderModel(modelID: "glm-4-plus").contextWindow,
                262_144,
                "256K, matching the runtime profile"
            )
        }

        t.test("providers round-trip through the store") { t in
            let defaults = UserDefaults(suiteName: "test-\(UUID().uuidString)")!
            let store = ModelProfileStore(defaults: defaults)

            t.expectEqual(
                store.loadProviders().count, 1,
                "starts with just the repository default"
            )

            let custom = ModelProvider(
                name: "Local MLX",
                baseURL: "http://127.0.0.1:8080/v1",
                apiKey: "not-needed",
                wireProtocol: .openai,
                models: [ProviderModel(modelID: "qwen3-30b", displayName: "Qwen3 30B")]
            )
            store.saveProviders([.repositoryDefault, custom])

            let loaded = store.loadProviders()
            t.expectEqual(loaded.count, 2, "count")
            t.expect(loaded[0].isRepositoryDefault, "default is always first")
            t.expectEqual(loaded[1].name, "Local MLX", "name")
            t.expectEqual(loaded[1].models.count, 1, "its model survived")
            t.expectEqual(loaded[1].models[0].displayName, "Qwen3 30B", "model name")
        }

        t.test("the repository default is never persisted twice") { t in
            // It is synthesized on load, so storing it would duplicate it.
            let defaults = UserDefaults(suiteName: "test-\(UUID().uuidString)")!
            let store = ModelProfileStore(defaults: defaults)
            store.saveProviders([.repositoryDefault, .repositoryDefault])
            let loaded = store.loadProviders()
            t.expectEqual(loaded.filter(\.isRepositoryDefault).count, 1, "exactly one")
        }

        t.test("the selection round-trips and falls back safely") { t in
            let defaults = UserDefaults(suiteName: "test-\(UUID().uuidString)")!
            let store = ModelProfileStore(defaults: defaults)

            // The fallback must be the default profile's *model* id, matching
            // AppModel.selectedModelID. Asserting the profile id here is what let
            // the mismatch ship: both are UUIDs, so nothing complained.
            t.expectEqual(
                store.loadSelection(), ModelProfile.repositoryDefault.modelID,
                "defaults to the repository default's model id"
            )
            let id = UUID()
            store.saveSelection(id)
            t.expectEqual(store.loadSelection(), id, "round trip")
        }
    }

    runner.suite("EnvCredential") { t in
        /// Writes a `.env` into a throwaway directory and returns its root.
        func fixture(_ contents: String) -> URL {
            let root = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("fa-env-\(UUID().uuidString)")
            try! FileManager.default.createDirectory(
                at: root, withIntermediateDirectories: true
            )
            try! contents.write(
                to: root.appendingPathComponent(".env"),
                atomically: true, encoding: .utf8
            )
            return root
        }

        t.test("reads a plain assignment") { t in
            let root = fixture("OPENAI_API_KEY=sk-plain-value")
            defer { try? FileManager.default.removeItem(at: root) }
            t.expectEqual(
                EnvCredential.value(of: "OPENAI_API_KEY", repositoryRoot: root),
                "sk-plain-value", "value"
            )
        }

        t.test("strips export prefixes and surrounding quotes") { t in
            let root = fixture("""
            export OPENAI_API_KEY="sk-quoted"
            OTHER='sk-single'
            """)
            defer { try? FileManager.default.removeItem(at: root) }
            t.expectEqual(
                EnvCredential.value(of: "OPENAI_API_KEY", repositoryRoot: root),
                "sk-quoted", "export + double quotes"
            )
            t.expectEqual(
                EnvCredential.value(of: "OTHER", repositoryRoot: root),
                "sk-single", "single quotes"
            )
        }

        t.test("a blank value reads as absent, not as an empty key") { t in
            // Returning "" here would send `Authorization: Bearer ` and fail at
            // the endpoint instead of falling back to the runtime's own lookup.
            let root = fixture("OPENAI_API_KEY=\nQUOTED_EMPTY=\"\"")
            defer { try? FileManager.default.removeItem(at: root) }
            t.expectNil(
                EnvCredential.value(of: "OPENAI_API_KEY", repositoryRoot: root),
                "bare empty"
            )
            t.expectNil(
                EnvCredential.value(of: "QUOTED_EMPTY", repositoryRoot: root),
                "quoted empty"
            )
        }

        t.test("comments are not credentials") { t in
            let root = fixture("# OPENAI_API_KEY=sk-commented-out\nREAL=yes")
            defer { try? FileManager.default.removeItem(at: root) }
            t.expectNil(
                EnvCredential.value(of: "OPENAI_API_KEY", repositoryRoot: root),
                "commented"
            )
        }

        t.test("a missing file or unknown name yields nil rather than throwing") { t in
            let root = fixture("PRESENT=1")
            defer { try? FileManager.default.removeItem(at: root) }
            t.expectNil(EnvCredential.value(of: "ABSENT", repositoryRoot: root), "unknown")
            t.expectNil(EnvCredential.value(of: "", repositoryRoot: root), "empty name")
            t.expectNil(
                EnvCredential.value(
                    of: "PRESENT",
                    repositoryRoot: URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")
                ),
                "missing .env"
            )
        }
    }

    runner.suite("credential fallback") { t in
        t.test("an empty key omits the variable so .env shows through") { t in
            // The whole mechanism: absent means "inherit", blank would mean
            // "override with nothing".
            let provider = ModelProvider(
                name: "Endpoint only",
                baseURL: "https://api.example.com/v1",
                apiKey: "",
                wireProtocol: .openai
            )
            let overlay = provider.environmentOverlay(modelID: "some-model")

            t.expect(
                overlay["OPENAI_API_KEY"] == nil,
                "the key must be absent, not empty"
            )
            t.expectEqual(
                overlay["OPENAI_BASE_URL"], "https://api.example.com/v1",
                "endpoint still overridden"
            )
            t.expectEqual(overlay["OPENAI_MODEL"], "some-model", "model still overridden")
            t.expect(provider.usesEnvironmentCredential, "flagged as env-backed")
        }

        t.test("a filled key is exported and the provider is not env-backed") { t in
            let provider = ModelProvider(
                name: "Self contained",
                baseURL: "https://api.example.com/v1",
                apiKey: "sk-in-app",
                wireProtocol: .anthropic
            )
            let overlay = provider.environmentOverlay(modelID: "m")
            t.expectEqual(overlay["OPENAI_API_KEY"], "sk-in-app", "exported")
            t.expect(!provider.usesEnvironmentCredential, "not env-backed")
        }

        t.test("the repository default is never treated as env-backed") { t in
            // It overrides nothing at all, so there is no credential decision to
            // surface in the UI for it.
            t.expect(
                !ModelProvider.repositoryDefault.usesEnvironmentCredential,
                "no badge for the default row"
            )
        }
    }

    // The first switch away from the repository default used to be a silent
    // no-op: selectModel validated the *current* selection, and the default's
    // sentinel id belongs to no provider, so the guard rejected every attempt to
    // leave it. Configuring a model and picking it did nothing at all.
    runner.suite("AppModel model selection") { t in
        // AppModel is @MainActor; main.swift runs synchronously on the main
        // thread, so the isolation genuinely holds and assumeIsolated asserts it
        // rather than dodging it.
        // Assertions stay outside the isolated closure: TestRunner is not Sendable
        // and cannot cross the boundary, so each closure returns plain values and
        // the expectations run on them here.
        func onMain<T: Sendable>(_ body: @MainActor () -> T) -> T {
            MainActor.assumeIsolated { body() }
        }

        @MainActor
        func makeModel() -> (AppModel, ProviderModel) {
            let defaults = UserDefaults(
                suiteName: "fa-test-\(UUID().uuidString)"
            )!
            let app = AppModel(defaults: defaults)
            let entry = ProviderModel(modelID: "glm-4-plus", displayName: "GLM 4 Plus")
            app.addOrUpdateProvider(
                ModelProvider(
                    name: "Zhipu",
                    baseURL: "https://open.bigmodel.cn/api/paas/v4",
                    apiKey: "sk-test",
                    wireProtocol: .openai,
                    models: [entry]
                )
            )
            return (app, entry)
        }

        t.test("saved retired modes migrate to react") { t in
            for oldMode in ["coding", "research", "unknown"] {
                let (mode, saved) = onMain { () -> (String, String?) in
                    let defaults = UserDefaults(suiteName: "fa-test-\(UUID().uuidString)")!
                    defaults.set(oldMode, forKey: "runtime.mode")
                    let app = AppModel(defaults: defaults)
                    app.selectMode(oldMode)
                    return (app.mode, defaults.string(forKey: "runtime.mode"))
                }
                t.expectEqual(mode, "react", "unsupported mode is not used")
                t.expectEqual(saved, "react", "preference migrated")
            }
        }

        t.test("a supported saved team mode survives restart") { t in
            let mode = onMain {
                let defaults = UserDefaults(suiteName: "fa-test-\(UUID().uuidString)")!
                defaults.set("agent_team", forKey: "runtime.mode")
                return AppModel(defaults: defaults).mode
            }
            t.expectEqual(mode, "agent_team", "supported selection preserved")
        }

        t.test("a fresh install starts on the repository default") { t in
            let (selected, resolved) = onMain { () -> (UUID, String?) in
                let (app, _) = makeModel()
                return (app.selectedModelID, app.resolvedSelection()?.1.modelID)
            }
            t.expectEqual(selected, ModelProfile.repositoryDefault.modelID, "sentinel id")
            t.expectNil(resolved, "sentinel resolves to no provider")
        }

        t.test("switching from the default to a configured model takes effect") { t in
            let (selected, expected, resolved) = onMain { () -> (UUID, UUID, String?) in
                let (app, entry) = makeModel()
                app.selectModel(entry.id)
                return (app.selectedModelID, entry.id, app.resolvedSelection()?.1.modelID)
            }
            t.expectEqual(selected, expected, "selection stored")
            t.expectEqual(resolved, "glm-4-plus", "resolves to the configured model")
        }

        t.test("switching back to the repository default is allowed") { t in
            let selected = onMain { () -> UUID in
                let (app, entry) = makeModel()
                app.selectModel(entry.id)
                app.selectModel(ModelProfile.repositoryDefault.modelID)
                return app.selectedModelID
            }
            t.expectEqual(
                selected, ModelProfile.repositoryDefault.modelID, "back to the sentinel"
            )
        }

        t.test("an unknown id is refused rather than stored") { t in
            let selected = onMain { () -> UUID in
                let (app, _) = makeModel()
                app.selectModel(UUID())
                return app.selectedModelID
            }
            t.expectEqual(
                selected, ModelProfile.repositoryDefault.modelID, "selection unchanged"
            )
        }

        t.test("isSelectable accepts the default and configured models only") { t in
            let (configured, isDefault, unknown) = onMain { () -> (Bool, Bool, Bool) in
                let (app, entry) = makeModel()
                return (
                    app.isSelectable(entry.id),
                    app.isSelectable(ModelProfile.repositoryDefault.modelID),
                    app.isSelectable(UUID())
                )
            }
            t.expect(configured, "configured model")
            t.expect(isDefault, "repository default")
            t.expect(!unknown, "unknown id")
        }

        t.test("the selection survives a reload from the same defaults") { t in
            let (restored, expected) = onMain { () -> (UUID, UUID) in
                let defaults = UserDefaults(suiteName: "fa-test-\(UUID().uuidString)")!
                let entry = ProviderModel(modelID: "glm-4-plus", displayName: "GLM 4 Plus")
                let first = AppModel(defaults: defaults)
                first.addOrUpdateProvider(
                    ModelProvider(
                        name: "Zhipu",
                        baseURL: "https://open.bigmodel.cn/api/paas/v4",
                        wireProtocol: .openai,
                        models: [entry]
                    )
                )
                first.selectModel(entry.id)

                let second = AppModel(defaults: defaults)
                return (second.selectedModelID, entry.id)
            }
            t.expectEqual(restored, expected, "restored")
        }
    }
}
