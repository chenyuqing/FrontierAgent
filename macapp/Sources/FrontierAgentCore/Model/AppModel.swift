import AppKit
import Foundation
import SwiftUI

/// Single source of truth for the UI.
///
/// Owns the child process, decodes its events into displayable state, and sends
/// commands back. Everything here runs on the main actor: SwiftUI observation
/// requires it, and it removes any question of which queue mutates what.
@Observable
@MainActor
public final class AppModel {
    // MARK: - Sub-state

    public let transcript = Transcript()
    public let run = RunState()

    // MARK: - Session

    public private(set) var hello: AgentEvent.Hello?
    public private(set) var todos: [AgentEvent.TodoItem] = []
    public private(set) var changes: [AgentEvent.ChangeRow] = []
    public private(set) var attachments: [AgentEvent.Attachment] = []
    public private(set) var pendingApproval: AgentEvent.ApprovalRequest?
    /// Diagnostics from the child's stderr, kept bounded for the log pane.
    public private(set) var diagnostics: [String] = []

    // MARK: - Runtime location

    public private(set) var location: RuntimeLocation?
    public private(set) var locationError: String?

    /// Directory the agent works in — the user's project, never the checkout.
    ///
    /// The agent creates `<cwd>/.apodex/runs/…` here and its deliverables land in
    /// that tree, so this is the single most consequential setting in the app.
    public private(set) var workingDirectory: URL?

    /// Onboarding is needed until both the runtime and a working folder exist.
    public var needsOnboarding: Bool { location == nil || workingDirectory == nil }

    // MARK: - UI preferences

    public var leftSidebarVisible = true
    public var rightSidebarVisible = true
    public var textScale: Double = 1.0
    public var browserPreferences: BrowserPreferences {
        didSet { browserPreferences.save(to: defaults) }
    }

    // MARK: - Composition

    public var composerText = ""

    // MARK: - Model and mode

    /// All providers, with the repository default always first.
    public private(set) var providers: [ModelProvider] = []
    /// The currently selected model ID (a ProviderModel.id).
    public private(set) var selectedModelID: UUID = ModelProfile.repositoryDefault.modelID

    /// Workflow mode, passed as `--mode`. These are the shipped profile names.
    public static let availableModes = ["react", "agent_team"]
    public private(set) var mode = "react"

    /// How much gets confirmed. Switchable mid-run, so this is not restricted to
    /// an idle session the way a model or workflow change is.
    public private(set) var permissionMode: PermissionMode = .ask

    /// Find the active provider and model for the current selection.
    public func resolvedSelection() -> (ModelProvider, ProviderModel)? {
        for provider in providers {
            if let model = provider.models.first(where: { $0.id == selectedModelID }) {
                return (provider, model)
            }
        }
        return nil
    }

    /// Whether an id names something the composer may switch to.
    ///
    /// The repository default is always selectable: its id is a sentinel that
    /// belongs to no provider, so a plain lookup would reject switching back to it.
    public func isSelectable(_ modelID: UUID) -> Bool {
        if modelID == ModelProfile.repositoryDefault.modelID { return true }
        return providers.contains { provider in
            provider.models.contains { $0.id == modelID }
        }
    }

    /// All selectable models across all providers, flattened for the composer menu.
    public func allModels() -> [(provider: ModelProvider, model: ProviderModel)] {
        providers.flatMap { provider in
            provider.models.map { (provider, $0) }
        }
    }

    // MARK: - Private

    private var process: AgentProcess?
    private var eventTask: Task<Void, Never>?
    private let store: RuntimeLocationStore
    private let defaults: UserDefaults
    private let modelStore: ModelProfileStore
    private let permissionStore: PermissionModeStore
    private static let maximumDiagnostics = 500

    public init(
        store: RuntimeLocationStore = UserDefaultsRuntimeStore(),
        defaults: UserDefaults = .standard
    ) {
        self.store = store
        self.defaults = defaults
        self.browserPreferences = BrowserPreferences(defaults: defaults)
        self.modelStore = ModelProfileStore(defaults: defaults)
        self.permissionStore = PermissionModeStore(defaults: defaults)
        restorePreferences()
        providers = modelStore.loadProviders()
        selectedModelID = modelStore.loadSelection()
        permissionMode = permissionStore.load()
        if let saved = defaults.string(forKey: "runtime.mode") {
            mode = Self.availableModes.contains(saved) ? saved : "react"
            defaults.set(mode, forKey: "runtime.mode")
        }
        if let root = store.loadRepositoryRoot() {
            adoptRepositoryRoot(root)
        }
        if let path = defaults.string(forKey: "runtime.workingDirectory"), !path.isEmpty {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            // Only restore it if it still exists; a folder on an unmounted volume
            // would otherwise fail at spawn time instead of at onboarding.
            if FileManager.default.fileExists(atPath: url.path) {
                setWorkingDirectory(url)
            }
        }
    }

    // MARK: - Preferences

    private func restorePreferences() {
        leftSidebarVisible = defaults.object(forKey: "ui.leftSidebar") as? Bool ?? true
        rightSidebarVisible = defaults.object(forKey: "ui.rightSidebar") as? Bool ?? true
        textScale = defaults.object(forKey: "ui.textScale") as? Double ?? 1.0
    }

    public func toggleLeftSidebar() {
        leftSidebarVisible.toggle()
        defaults.set(leftSidebarVisible, forKey: "ui.leftSidebar")
    }

    public func toggleRightSidebar() {
        rightSidebarVisible.toggle()
        defaults.set(rightSidebarVisible, forKey: "ui.rightSidebar")
    }

    public func setTextScale(_ scale: Double) {
        textScale = min(2.0, max(0.8, scale))
        defaults.set(textScale, forKey: "ui.textScale")
    }

    public func adjustTextScale(by delta: Double) {
        setTextScale(textScale + delta)
    }

    // MARK: - Model and mode selection

    /// Add a new provider or update an existing one.
    public func addOrUpdateProvider(_ provider: ModelProvider) {
        if let index = providers.firstIndex(where: { $0.id == provider.id }) {
            providers[index] = provider
        } else {
            providers.append(provider)
        }
        modelStore.saveProviders(providers)
    }

    /// Remove a provider by ID.
    public func deleteProvider(_ id: UUID) {
        // If the deleted provider contains the currently selected model, switch back to default.
        if let provider = providers.first(where: { $0.id == id }),
           provider.models.contains(where: { $0.id == selectedModelID }) {
            selectedModelID = ModelProfile.repositoryDefault.modelID
            modelStore.saveSelection(selectedModelID)
        }
        providers.removeAll { $0.id == id }
        modelStore.saveProviders(providers)
    }

    /// Selects a model, restarting the run so the change takes effect.
    ///
    /// The model is a spawn-time argument — there is no runtime switch — so this
    /// restarts the child. When a session exists it restarts with `--resume`, which
    /// the runtime explicitly supports redirecting at a different endpoint: an
    /// explicit `--model` outranks the resumed session's own model. History is
    /// preserved, so "retry this with a stronger model" works.
    public func selectModel(_ modelID: UUID) {
        guard !run.phase.isActive else { return }
        guard modelID != selectedModelID else { return }
        // Validate the *target*, not the current selection. Checking the latter
        // made the first switch away from the repository default a no-op: that
        // default's sentinel id belongs to no provider, so the guard rejected
        // every attempt to leave it.
        guard isSelectable(modelID) else { return }

        selectedModelID = modelID
        modelStore.saveSelection(modelID)

        guard let sessionID = hello?.sessionID else { return }
        if let (provider, model) = resolvedSelection() {
            let label = provider.isRepositoryDefault
                ? "Repository default"
                : "\(provider.name) · \(model.displayName)"
            transcript.append(
                kind: .note,
                text: "Switched to \(label). Continuing this session with it."
            )
        }
        restart(resuming: sessionID)
    }

    /// Changes the workflow mode. Same restart semantics as `selectModel`.
    ///
    /// A resumed session keeps its own mode, so this deliberately starts fresh:
    /// switching a ReAct conversation into Agent Team mid-thread would hand a
    /// coordinator a history it never produced.
    public func selectMode(_ newMode: String) {
        guard !run.phase.isActive else { return }
        guard newMode != mode, Self.availableModes.contains(newMode) else { return }
        mode = newMode
        defaults.set(newMode, forKey: "runtime.mode")

        guard hello != nil else { return }
        transcript.append(
            kind: .note,
            text: "Mode is now \(newMode). This starts a new session."
        )
        restart(resuming: nil)
    }

    /// Changes how much gets confirmed.
    ///
    /// Unlike a model or workflow change this never restarts the child: the runtime
    /// reads the approver's flags fresh on every tool call, so a stdin command takes
    /// effect at the next one. That matters most in the case people actually hit —
    /// a long run stuck answering prompts, where restarting would throw away the
    /// turn in flight.
    ///
    /// Requests already on screen stay pending on purpose. Auto-answering them
    /// would approve an action you were still reading.
    public func selectPermissionMode(_ newMode: PermissionMode) {
        guard newMode != permissionMode else { return }
        permissionMode = newMode
        permissionStore.save(newMode)

        // No child yet: the new mode ships as a spawn argument instead.
        guard process != nil else { return }
        let delivered = process?.send(.setPermissionMode(newMode)) ?? false

        if !delivered {
            transcript.append(
                kind: .error,
                text: "Could not switch to \(newMode.displayName) — "
                    + "the runtime did not accept the command. "
                    + "It applies to the next session."
            )
            return
        }

        var text = "Permission mode: \(newMode.displayName). \(newMode.explanation)."
        if pendingApproval != nil {
            text += " The request on screen still needs an answer."
        }
        transcript.append(kind: .note, text: text)
    }

    /// Stops the current child and starts a replacement.
    ///
    /// A running task is stopped cooperatively first, so the engine lands at a turn
    /// boundary with its checkpoint written — otherwise a resume would lose the
    /// turn in flight.
    private func restart(resuming sessionID: String?) {
        if run.phase.isActive {
            process?.send(.stop)
        }
        process?.requestShutdown()
        process = nil
        eventTask?.cancel()
        eventTask = nil
        hello = nil
        run.reset()
        startSession(resuming: sessionID)
    }

    // MARK: - Runtime location

    /// Validates and adopts a repository root, persisting it on success.
    public func adoptRepositoryRoot(_ root: URL) {
        switch RuntimeLocator.validate(repositoryRoot: root) {
        case .success(let location):
            self.location = location
            self.locationError = nil
            // Deliberately NOT defaulted to the checkout. The agent writes into
            // `<cwd>/.apodex`, so pointing it at its own source tree makes it
            // operate on the tool rather than on the user's work — and it
            // collides with state left by terminal runs there, which the runtime
            // fail-closes on rather than deleting.
            store.saveRepositoryRoot(root)
        case .failure(let error):
            self.location = nil
            self.locationError = error.description
        }
    }

    /// Sets and persists the working folder.
    ///
    /// Rejects the checkout itself: the agent would then write `.apodex/runs` into
    /// its own source tree, and terminal runs leave state there that the runtime
    /// refuses to overwrite — a confusing failure for something the app can just
    /// prevent.
    @discardableResult
    public func setWorkingDirectory(_ url: URL) -> Bool {
        guard !run.phase.isActive else { return false }
        if let location, url.standardizedFileURL == location.repositoryRoot.standardizedFileURL {
            locationError = """
                That is the FrontierAgent checkout itself. Choose a project folder \
                instead — the agent writes its runs and deliverables into the folder \
                you pick.
                """
            return false
        }
        locationError = nil
        if workingDirectory != url { stopSession(); transcript.clear(); todos = []; changes = []; attachments = [] }
        workingDirectory = url
        defaults.set(url.path, forKey: "runtime.workingDirectory")
        return true
    }

    // MARK: - Session lifecycle

    /// Starts a child process, replacing any existing one.
    ///
    /// One process serves one session: the runtime's todo store is a
    /// process-global, so two concurrent sessions in one process would interleave
    /// their task boards.
    public func startSession(resuming sessionID: String? = nil) {
        guard !run.phase.isActive else { return }
        guard let location, let workingDirectory else { return }
        let sameSession = sessionID != nil && sessionID == hello?.sessionID
        stopSession()
        if !sameSession {
            transcript.clear(); todos = []; changes = []; attachments = []
            if let sessionID, let saved = resumableSessions().first(where: { $0.id == sessionID }) {
                do { try saved.restoreTranscript(transcript) }
                catch { transcript.append(kind: .error, text: "Could not load saved messages: \(error.localizedDescription)") }
            }
        }

        let selection = resolvedSelection()
        var environment = selection.map { provider, model in
            provider.environmentOverlay(model: model)
        } ?? [:]
        environment.merge(browserPreferences.environmentOverlay) { _, new in new }
        let configuration = AgentProcess.Configuration(
            location: location,
            workingDirectory: workingDirectory,
            mode: mode,
            // Passed as an explicit --model so it outranks a resumed session's
            // own model; that is what makes "switch model, keep the thread" work.
            model: selection?.1.modelID,
            resumeSessionID: sessionID,
            permissionMode: permissionMode,
            environmentOverlay: environment
        )
        let process = AgentProcess(configuration: configuration)
        self.process = process

        // The stream is consumed by one task that ends when the stream finishes,
        // which happens on child exit. No manual cancellation bookkeeping, and
        // no closure retaining the model.
        eventTask = Task { [weak self] in
            for await message in process.messages {
                guard !Task.isCancelled, let self, self.process === process else { return }
                self.handle(message)
            }
        }

        do {
            try process.start()
        } catch {
            self.process = nil
            eventTask?.cancel()
            eventTask = nil
            run.fail("Could not start the runtime: \(error.localizedDescription)")
            transcript.append(
                kind: .error,
                text: "Could not start \(location.executable.path): \(error.localizedDescription)"
            )
        }
    }

    /// Starts a new session, clearing the transcript.
    ///
    /// Distinct from `startSession()`: this also drops the visible history, so the
    /// window matches the fresh conversation rather than showing the previous one
    /// above a new session's output.
    public func startFreshSession() {
        guard !run.phase.isActive else { return }
        transcript.clear()
        todos = []
        changes = []
        attachments = []
        startSession()
    }

    /// Surfaces a sidebar-level failure in the transcript.
    ///
    /// Rename and delete are file operations the user initiated, so a failure needs
    /// to be visible rather than swallowed — the transcript is where the app already
    /// reports things that went wrong.
    public func reportSidebarError(_ message: String) {
        transcript.append(kind: .error, text: message)
    }

    /// Ends the current session without waiting. Safe to call when none exists.
    public func stopSession() {
        process?.requestShutdown()
        process = nil
        eventTask?.cancel()
        eventTask = nil
        hello = nil
        pendingApproval = nil
        run.reset()
    }

    /// Synchronous teardown for app exit.
    ///
    /// Called from `applicationWillTerminate`, so it must finish before the
    /// process image goes away — an orphaned child would keep holding the run
    /// directory. Escalates request → SIGTERM → SIGKILL.
    public func shutDownForQuit() {
        eventTask?.cancel()
        eventTask = nil
        process?.terminateSynchronously()
        process = nil
    }

    public var isSessionRunning: Bool { process?.isRunning ?? false }

    /// PID of the child, or 0 when none is running. Diagnostics only.
    public var sessionProcessIdentifier: Int32 { process?.processIdentifier ?? 0 }

    // MARK: - User actions

    /// Submits the composer's contents.
    ///
    /// Starts a session on demand, so the first message does not require the user
    /// to think about process lifecycle. While a run is active the runtime queues
    /// the text as steering, injected at the next turn boundary.
    public func submitComposer() {
        let text = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        let active = run.phase.isActive
        let command: AgentCommand = active ? .steer(text: text) : .task(text: text)
        do { _ = try command.encodedLine() }
        catch {
            transcript.append(kind: .error, text: error.localizedDescription)
            return
        }

        if process == nil { startSession(resuming: hello?.sessionID) }
        guard let process else { return }

        guard process.send(command) else {
            transcript.append(kind: .error, text: "Could not send the message. Your draft has been kept; restart the session and try again.")
            return
        }
        composerText = ""
        transcript.append(kind: .user, text: text)
        if !active { run.begin() }
    }

    /// Requests a cooperative stop.
    ///
    /// The engine lands at the next turn boundary, after its checkpoint is
    /// written, so partial work survives and the session can be resumed. This is
    /// why it is not a signal.
    public func requestStop() {
        guard let process, run.phase.isActive else { return }
        run.setPhase(.stopping)
        pendingApproval = nil
        process.send(.stop)
    }

    /// Answers the pending approval.
    ///
    /// `feedback` redirects: non-empty text is fed back to the agent as the
    /// declined call's result so it can adjust, which is more useful than a bare
    /// refusal.
    public func respondToApproval(approved: Bool, feedback: String = "", remember: Bool = false) {
        guard let request = pendingApproval, let process else { return }
        pendingApproval = nil
        process.send(
            .approvalResponse(
                id: request.id, approved: approved, feedback: feedback, remember: remember
            )
        )
        run.setPhase(.runningTool(name: request.name))
    }

    public func attach(urls: [URL]) {
        guard let process else { return }
        process.send(.task(text: "", attachments: urls.map(\.path)))
    }

    /// Opens the run's outputs directory in Finder, selecting it.
    ///
    /// The path comes from the runtime's `hello`, which reports the value the
    /// session itself set. Building it here would break for container runs, where
    /// the agent-visible path is not the host path.
    public func revealOutputsInFinder() {
        guard let path = hello?.revealableOutputsPath, !path.isEmpty else { return }
        let url = URL(fileURLWithPath: path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
            transcript.append(kind: .note, text: "No outputs directory yet: \(path)")
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// True when there is somewhere to reveal.
    public var canRevealOutputs: Bool {
        guard let path = hello?.revealableOutputsPath, !path.isEmpty else { return false }
        return FileManager.default.fileExists(atPath: path)
    }

    /// Resumable sessions for this working directory, newest first.
    ///
    /// Read from disk rather than tracked in memory: the runtime rewrites
    /// `session.json` every turn, and its write is best-effort, so the
    /// authoritative answer to "can this be resumed" is whether the file is there.
    public func resumableSessions() -> [ResumableSession] {
        guard let workingDirectory else { return [] }
        return ResumableSession.discover(in: workingDirectory)
    }

    // MARK: - Event handling

    func handle(_ message: AgentProcess.Message) {
        switch message {
        case .event(let event):
            apply(event)
        case .diagnostic(let line):
            appendDiagnostic(line)
        case .undecodable(let line, let reason):
            appendDiagnostic("undecodable event (\(reason)): \(line)")
        case .terminated(let termination):
            handleTermination(termination)
        }
    }

    private func appendDiagnostic(_ line: String) {
        diagnostics.append(line)
        if diagnostics.count > Self.maximumDiagnostics {
            diagnostics.removeFirst(diagnostics.count - Self.maximumDiagnostics)
        }
    }

    private func handleTermination(_ termination: AgentProcess.Termination) {
        process = nil
        pendingApproval = nil
        switch termination {
        case .exited(let code) where code == 0:
            if run.phase.isActive { run.finish(stoppedBy: "exited") }
        case .exited(let code):
            run.fail("The runtime exited with code \(code).")
            transcript.append(kind: .error, text: "Runtime exited with code \(code).")
        case .uncaughtSignal(let signal):
            run.fail("The runtime was killed by signal \(signal).")
            transcript.append(kind: .error, text: "Runtime killed by signal \(signal).")
        }
    }

    private func apply(_ event: AgentEvent) {
        switch event.payload {
        case .hello(let hello):
            self.hello = hello
            if Self.availableModes.contains(hello.mode) {
                mode = hello.mode
                defaults.set(mode, forKey: "runtime.mode")
            }
            // Trust the child over the stored preference. They diverge when an
            // older runtime does not understand the flag, and the chip must not
            // claim a mode that is not in force.
            if hello.permissionMode != permissionMode {
                permissionMode = hello.permissionMode
            }
            run.noteTurn(turn: 0, maxTurns: 0, toolCalls: 0)

        case .delta(let delta):
            run.setPhase(delta.channel == .thinking ? .thinking : .responding)
            transcript.appendDelta(
                delta.text, channel: delta.channel, attemptID: delta.attemptID
            )

        case .attempt(let attempt):
            // The runtime threw this attempt away and will resample; drop its
            // text so the same answer does not appear twice.
            if attempt.discard {
                transcript.discardAttempt(attempt.attemptID)
            }
            run.noteTimeToFirstToken(attempt.timeToFirstTokenMilliseconds)

        case .turnEnd:
            transcript.endStreaming()

        case .turnText(let aiText, let thinking):
            // A provider that did not stream: the whole turn arrives at once.
            if !thinking.isEmpty {
                transcript.append(kind: .thinking, text: thinking)
            }
            if !aiText.isEmpty {
                transcript.append(kind: .assistant, text: aiText)
            }

        case .turn(let turn, let maxTurns, let toolCalls):
            run.noteTurn(turn: turn, maxTurns: maxTurns, toolCalls: toolCalls)

        case .loopStart(let maxTurns):
            run.noteLoopStart(maxTurns: maxTurns)

        case .loopEnd, .loopCancelled:
            transcript.endStreaming()

        case .toolCall(let call):
            run.setPhase(.runningTool(name: call.name))
            transcript.append(
                kind: .toolCall(
                    name: call.name, callID: call.callID, dangerous: call.dangerous
                ),
                text: Self.describe(call)
            )

        case .toolResult(let result):
            transcript.appendToolResult(
                name: result.name, callID: result.callID, result: result.result,
                isError: result.isError, milliseconds: result.milliseconds
            )

        case .activity:
            break  // timeline detail; the tool call and result already show it

        case .diff(let text, let added, let removed):
            transcript.append(kind: .diff(added: added, removed: removed), text: text)

        case .approvalRequest(let request):
            pendingApproval = request
            run.setPhase(.awaitingApproval(name: request.name))

        case .approvalCancelled(let id):
            if pendingApproval?.id == id {
                pendingApproval = nil
                if case .awaitingApproval = run.phase { run.setPhase(.thinking) }
            }

        case .todos(let items):
            todos = items

        case .changes(let rows):
            changes = rows

        case .planReview(let plan):
            transcript.append(kind: .note, text: plan)

        case .usage(let total, let contextPercentLeft, _):
            run.noteUsage(total: total, contextPercentLeft: contextPercentLeft)

        case .working(let active):
            if active, !run.phase.isActive { run.setPhase(.thinking) }

        case .taskBegin:
            if !run.phase.isActive { run.begin() }

        case .taskEnd(let stopped, let cancelled):
            transcript.endStreaming()
            pendingApproval = nil
            if stopped || cancelled { run.finish(stoppedBy: "paused") }
            else if run.phase.isActive { run.finish(stoppedBy: "completed") }

        case .stopping:
            pendingApproval = nil
            run.setPhase(.stopping)

        case .final(let completion):
            transcript.endStreaming()
            transcript.append(
                kind: .final(stoppedBy: completion.stoppedBy), text: completion.text
            )
            run.finish(stoppedBy: completion.stoppedBy)

        case .incomplete(let completion):
            transcript.endStreaming()
            transcript.append(
                kind: .final(stoppedBy: completion.stoppedBy), text: completion.text
            )
            run.finish(stoppedBy: completion.stoppedBy)

        case .note(let message):
            transcript.append(kind: .note, text: message)

        case .error(let message):
            transcript.append(kind: .error, text: message)
            if message.hasPrefix("task failed:") { run.fail(message) }

        case .llmFailure(let message, let configurationError):
            let prefix = configurationError
                ? "Configuration problem — check your API key, model, and base URL.\n"
                : ""
            transcript.append(kind: .error, text: prefix + message)
            run.fail(message)

        case .queued(let text):
            transcript.append(kind: .note, text: "Queued for the next turn: \(text)")

        case .attachments(let items):
            attachments = items

        case .resumed(let sessionID, let messages):
            transcript.append(
                kind: .note,
                text: "Resumed \(sessionID) with \(messages) prior message(s)."
            )

        case .banner, .echoUser, .pong, .rule:
            break

        case .exit:
            break  // the process's own termination is authoritative

        case .unknown(let type):
            appendDiagnostic("unknown event type from a newer runtime: \(type)")
        }
    }

    /// One-line summary of a tool call for the transcript.
    ///
    /// `bash` shows its command verbatim: the risk of a shell call is entirely in
    /// the command text, so eliding it would hide exactly what the user needs to
    /// see before approving.
    static func describe(_ call: AgentEvent.ToolCall) -> String {
        if call.name == "bash", let command = call.arguments["command"]?.stringValue {
            return command
        }
        let interesting = ["path", "file_path", "filename", "query", "url", "pattern"]
        for key in interesting {
            if let value = call.arguments[key]?.stringValue, !value.isEmpty {
                return value
            }
        }
        guard !call.arguments.isEmpty else { return "" }
        return call.arguments
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value.description)" }
            .joined(separator: " ")
    }
}
