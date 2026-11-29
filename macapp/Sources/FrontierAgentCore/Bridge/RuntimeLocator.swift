import Foundation

/// Finds and validates the Python runtime the app drives.
///
/// The app does not embed Python. It runs the `frontier-agent` console script
/// from a repository checkout's virtual environment, which the user points at
/// once. Validating that choice up front — rather than discovering it when a
/// spawn fails — is the difference between one clear message at onboarding and
/// an opaque failure mid-task.
public struct RuntimeLocation: Equatable, Sendable {
    /// Repository root, containing `.venv` and the `apodex` package.
    public let repositoryRoot: URL
    /// The `frontier-agent` executable inside `.venv/bin`.
    public let executable: URL

    public init(repositoryRoot: URL, executable: URL) {
        self.repositoryRoot = repositoryRoot
        self.executable = executable
    }
}

/// Why a candidate directory cannot be used.
public enum RuntimeLocatorError: Error, Equatable, CustomStringConvertible, Sendable {
    case notADirectory(path: String)
    case missingVirtualEnv(path: String)
    case missingExecutable(path: String)
    case notExecutable(path: String)
    case missingBridge(path: String)

    public var description: String {
        switch self {
        case .notADirectory(let path):
            return "\(path) is not a directory."
        case .missingVirtualEnv(let path):
            return """
                No virtual environment at \(path).
                Create one from the repository root with: uv sync --extra dev
                """
        case .missingExecutable(let path):
            return """
                \(path) does not exist.
                The environment exists but FrontierAgent is not installed into it. \
                Run: uv sync --extra dev
                """
        case .notExecutable(let path):
            return "\(path) is not executable. Check its permissions."
        case .missingBridge(let path):
            return """
                This checkout has no GUI bridge (\(path) is missing).
                Update it to a revision that includes apodex/bridge/.
                """
        }
    }
}

public enum RuntimeLocator {
    /// Relative path of the console script inside a virtual environment.
    static let executableSubpath = ".venv/bin/frontier-agent"
    /// A file that must exist for this checkout to speak JSONL. Checking for it
    /// turns "the app hangs waiting for `hello`" into a precise message.
    static let bridgeSubpath = "apodex/bridge/__init__.py"

    /// Validates a candidate repository root.
    ///
    /// `fileManager` is injectable so tests can run against a fixture tree
    /// rather than a real 300MB checkout.
    public static func validate(
        repositoryRoot: URL,
        fileManager: FileManager = .default
    ) -> Result<RuntimeLocation, RuntimeLocatorError> {
        var isDirectory: ObjCBool = false
        let rootPath = repositoryRoot.path
        guard fileManager.fileExists(atPath: rootPath, isDirectory: &isDirectory),
              isDirectory.boolValue
        else {
            return .failure(.notADirectory(path: rootPath))
        }

        let venv = repositoryRoot.appendingPathComponent(".venv")
        guard fileManager.fileExists(atPath: venv.path) else {
            return .failure(.missingVirtualEnv(path: venv.path))
        }

        let bridge = repositoryRoot.appendingPathComponent(bridgeSubpath)
        guard fileManager.fileExists(atPath: bridge.path) else {
            return .failure(.missingBridge(path: bridge.path))
        }

        let executable = repositoryRoot.appendingPathComponent(executableSubpath)
        guard fileManager.fileExists(atPath: executable.path) else {
            return .failure(.missingExecutable(path: executable.path))
        }
        guard fileManager.isExecutableFile(atPath: executable.path) else {
            return .failure(.notExecutable(path: executable.path))
        }

        return .success(
            RuntimeLocation(repositoryRoot: repositoryRoot, executable: executable)
        )
    }
}

/// Persists the chosen runtime location across launches.
///
/// A protocol so tests do not touch the real user defaults, and so a future
/// sandboxed build can swap in a security-scoped bookmark store without
/// changing callers.
public protocol RuntimeLocationStore: AnyObject {
    func loadRepositoryRoot() -> URL?
    func saveRepositoryRoot(_ url: URL?)
}

public final class UserDefaultsRuntimeStore: RuntimeLocationStore {
    private let defaults: UserDefaults
    private let key = "runtime.repositoryRoot"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func loadRepositoryRoot() -> URL? {
        guard let path = defaults.string(forKey: key), !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    public func saveRepositoryRoot(_ url: URL?) {
        guard let url else {
            defaults.removeObject(forKey: key)
            return
        }
        defaults.set(url.path, forKey: key)
    }
}
