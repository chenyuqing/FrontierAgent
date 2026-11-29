import Foundation

/// How much the agent confirms with you before it acts.
///
/// The raw values are the runtime's own names — they cross the bridge as-is, both
/// on the command line (`--permission-mode`) and over stdin, so renaming a case
/// here silently breaks the wire. Add a case rather than repurposing one.
///
/// One guarantee holds in every mode, including ``bypass``: commands the runtime
/// classifies as *blocked* are refused outright, never surfaced as a prompt and
/// never auto-approved. Those are the unrecoverable ones — writes escaping the
/// workspace, disk formatting, fork bombs. `bypass` removes *your* confirmation
/// step, not the runtime's floor.
public enum PermissionMode: String, CaseIterable, Identifiable, Codable, Sendable {
    /// Ask before anything risky. The default, and the only mode that pauses.
    case ask
    /// Act without asking, but still assess risk and refuse blocked commands.
    case auto
    /// Skip risk assessment too. Blocked commands are still refused.
    case bypass

    public var id: String { rawValue }

    /// Menu and chip label.
    public var displayName: String {
        switch self {
        case .ask: return "询问"
        case .auto: return "自动"
        case .bypass: return "放行"
        }
    }

    /// One line of consequence, shown under the label in the menu.
    public var explanation: String {
        switch self {
        case .ask: return "每个有风险的操作都先问你"
        case .auto: return "不再询问，仍然评估风险"
        case .bypass: return "跳过风险评估，仅保留硬性拒绝"
        }
    }

    public var symbolName: String {
        switch self {
        case .ask: return "hand.raised"
        case .auto: return "bolt"
        case .bypass: return "bolt.horizontal.circle"
        }
    }

    /// `bypass` is tinted to stay legible as an armed state rather than a setting
    /// that blends into the toolbar.
    public var isElevated: Bool { self == .bypass }

    /// Whether a run in this mode can stop and wait for you.
    ///
    /// Read before showing anything that implies a pending decision: in the two
    /// unattended modes no approval will ever arrive, so a spinner that says
    /// "waiting for you" would describe a state that cannot occur.
    public var pausesForApproval: Bool { self == .ask }
}

/// Remembers the chosen mode across launches.
///
/// Deliberately *not* stored per session: the mode describes how you want to work
/// right now, not a property of a conversation, so resuming an old session must
/// not silently re-arm `bypass` from whenever it was saved.
public final class PermissionModeStore {
    private let defaults: UserDefaults
    private let key = "permissions.mode"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> PermissionMode {
        guard let raw = defaults.string(forKey: key),
              let mode = PermissionMode(rawValue: raw)
        else {
            return .ask
        }
        return mode
    }

    public func save(_ mode: PermissionMode) {
        defaults.set(mode.rawValue, forKey: key)
    }
}
