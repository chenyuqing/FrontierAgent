import Foundation

// Test entry point. See Package.swift for why this is an executable rather than
// a `.testTarget`: XCTest and swift-testing both ship with Xcode, which is not
// installed on the target machine.
//
// Run with: swift run FrontierAgentCoreTests

let runner = TestRunner()

runEventDecoderTests(runner)
runLineBufferTests(runner)
runTranscriptTests(runner)
runRuntimeLocatorTests(runner)
runCommandTests(runner)
runModelConfigTests(runner)
runModelFetcherTests(runner)
runSessionTests(runner)
runPermissionModeTests(runner)
runBrowserPreferencesTests(runner)
runLifecycleTests(runner)
runIntegrationTests(runner)

exit(runner.finish())
