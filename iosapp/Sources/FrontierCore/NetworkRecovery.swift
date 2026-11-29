import Foundation

/// Retain the transport failure across the native Codex relay boundary.
/// A failed/incomplete answer has not executed any FA tools and can be requested again.
public struct ModelNetworkError: Error, LocalizedError, Sendable {
    public let code: URLError.Code
    public init(_ code: URLError.Code) { self.code = code }
    public var errorDescription: String? {
        switch code {
        case .timedOut: "模型接口等待超时，研究进度已保存，可点击重试继续"
        case .notConnectedToInternet: "当前网络不可用，研究进度已保存，恢复网络后可点击重试"
        default: "与模型服务的连接中断，研究进度已保存，可点击重试继续"
        }
    }
}

public enum NetworkRecovery {
    public static func isTransient(_ error: Error) -> Bool {
        let code = (error as? ModelNetworkError)?.code ?? (error as? URLError)?.code
        return code == .networkConnectionLost || code == .timedOut || code == .notConnectedToInternet
    }
}
