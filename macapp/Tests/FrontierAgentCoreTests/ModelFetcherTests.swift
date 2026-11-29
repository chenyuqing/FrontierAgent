import FrontierAgentCore
import Foundation

/// Base-URL normalization for the model-discovery probe.
///
/// `URL(string:)` accepts several shapes that later produce a request nobody
/// asked for — a bare host, a stray trailing space, a pasted full endpoint. Those
/// used to surface as a confusing wrong model list instead of an error, so each
/// one is pinned here.
func runModelFetcherTests(_ runner: TestRunner) {
    runner.suite("ModelFetcher.normalizedBase") { t in
        func probe(_ raw: String) -> String? {
            ModelFetcher.normalizedBase(raw)?
                .appendingPathComponent("models").absoluteString
        }

        t.test("a well-formed base URL is left alone") { t in
            t.expectEqual(
                probe("https://api.deepseek.com/v1"),
                "https://api.deepseek.com/v1/models",
                "deepseek"
            )
            t.expectEqual(
                probe("https://open.bigmodel.cn/api/paas/v4"),
                "https://open.bigmodel.cn/api/paas/v4/models",
                "a deeper path is preserved"
            )
        }

        t.test("a trailing slash does not produce a doubled one") { t in
            t.expectEqual(
                probe("https://api.openai.com/v1/"),
                "https://api.openai.com/v1/models",
                "single slash"
            )
        }

        t.test("surrounding whitespace is trimmed, not percent-encoded") { t in
            // This is the one that silently broke: the space became %20 in the
            // path, so the probe hit a URL that could never answer.
            t.expectEqual(
                probe("  https://api.deepseek.com/v1 "),
                "https://api.deepseek.com/v1/models",
                "trimmed"
            )
        }

        t.test("a missing scheme is assumed to be https") { t in
            t.expectEqual(
                probe("api.deepseek.com/v1"),
                "https://api.deepseek.com/v1/models",
                "scheme added"
            )
        }

        t.test("a pasted full endpoint is reduced to its base") { t in
            // Someone copying from provider docs pastes the chat path; appending
            // /models to it yields .../chat/completions/models.
            t.expectEqual(
                probe("https://api.example.com/v1/chat/completions"),
                "https://api.example.com/v1/models",
                "chat/completions stripped"
            )
            t.expectEqual(
                probe("https://api.example.com/v1/responses"),
                "https://api.example.com/v1/models",
                "responses stripped"
            )
        }

        t.test("input that cannot be trusted is rejected rather than guessed") { t in
            t.expectNil(ModelFetcher.normalizedBase(""), "empty")
            t.expectNil(ModelFetcher.normalizedBase("   "), "whitespace only")
            t.expectNil(ModelFetcher.normalizedBase("ftp://example.com/v1"), "wrong scheme")
            t.expectNil(ModelFetcher.normalizedBase("not a url at all"), "spaces in host")
        }

        t.test("http is allowed for a local endpoint") { t in
            // Local runtimes are served over plain http; rejecting it would make
            // the probe useless for them.
            t.expectEqual(
                probe("http://127.0.0.1:8000/v1"),
                "http://127.0.0.1:8000/v1/models",
                "loopback"
            )
        }
    }

    runner.suite("ModelFetcher.FetchError") { t in
        t.test("a rejected key and a wrong URL read differently") { t in
            // One message covering both sends people to check the field that was
            // already right.
            let key = ModelFetcher.FetchError.unauthorized(401).errorDescription ?? ""
            let url = ModelFetcher.FetchError.notFound.errorDescription ?? ""

            t.expect(key.contains("API Key"), "401 should name the key")
            t.expect(!key.contains("Base URL"), "401 should not blame the URL")
            t.expect(url.contains("Base URL"), "404 should name the URL")
            t.expect(!url.contains("API Key"), "404 should not blame the key")
        }

        t.test("the invalid-URL message shows the expected shape") { t in
            let text = ModelFetcher.FetchError.invalidURL.errorDescription ?? ""
            t.expect(text.contains("https://"), "should show an example")
        }
    }
}
