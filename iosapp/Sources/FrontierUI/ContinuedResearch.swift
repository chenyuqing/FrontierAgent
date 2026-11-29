#if os(iOS)
import UIKit
@preconcurrency import BackgroundTasks

/// User-initiated work only. System expiration always cancels and checkpoints FA.
@MainActor final class ContinuedResearch {
    // FA has one running request at a time; a concrete registered identifier also works on iOS 26.
    private let taskIdentifier = "ai.frontier.native.research.active"
    private var registered = false
    private var identifier: String?
    private var active: BGTask?
    private var cancel: (() -> Void)?
    private var status: ((String) -> Void)?
    var running: Bool { active != nil }
    func begin(title: String, cancel: @escaping () -> Void, status: @escaping (String) -> Void) {
        guard #available(iOS 26.0, *) else { status("当前系统仅支持短时后台，长任务请保持前台"); return }
        end(success: false)
        self.cancel = cancel; self.status = status
        if !registered {
            registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: .main) { [weak self] task in
                MainActor.assumeIsolated {
                    guard let self, let expected = self.identifier, task.identifier == expected,
                          let continued = task as? BGContinuedProcessingTask else { task.setTaskCompleted(success: false); return }
                    self.active = task
                    continued.progress.totalUnitCount = 40
                    continued.progress.completedUnitCount = 0
                    task.expirationHandler = { [weak self] in
                        Task { @MainActor in
                            guard let self else { return }
                            self.status?("系统结束后台运行，已请求保存进度；可回到应用重试")
                            self.cancel?(); self.end(success: false)
                        }
                    }
                    self.status?("已获系统后台执行许可，退到桌面可继续；系统仍可能中断")
                }
            }
        }
        guard registered else { status("后台注册不可用，长任务请保持前台"); return }
        let id = taskIdentifier
        identifier = id
        let request = BGContinuedProcessingTaskRequest(identifier: id, title: "Frontier 正在研究", subtitle: String(title.prefix(80)))
        request.strategy = .fail
        status("正在申请后台运行许可")
        do { try BGTaskScheduler.shared.submit(request) }
        catch { identifier = nil; status("系统暂未允许持续后台，长任务请保持前台") }
    }
    func update(completedSteps: Int, status: String) {
        guard #available(iOS 26.0, *), let continued = active as? BGContinuedProcessingTask else { return }
        // Real completed model/tool steps; never advance a fake timer percentage.
        let done = Int64(completedSteps)
        continued.progress.totalUnitCount = max(40, done + 1)
        continued.progress.completedUnitCount = done
        continued.updateTitle("Frontier 正在研究", subtitle: String(status.prefix(80)))
    }
    func end(success: Bool) {
        if #available(iOS 26.0, *), let continued = active as? BGContinuedProcessingTask, success {
            continued.progress.completedUnitCount = continued.progress.totalUnitCount
        }
        active?.expirationHandler = nil
        active?.setTaskCompleted(success: success); active = nil
        if let identifier { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier) }
        identifier = nil; cancel = nil; status = nil
    }
}
#endif
