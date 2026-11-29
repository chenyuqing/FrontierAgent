import SwiftUI

/// The window's content: collapsible sidebars around a transcript column.
///
/// `NavigationSplitView` gives adaptive layout, the system's own sidebar
/// animation, and column visibility as a binding — which is what makes the
/// collapse commands in the View menu work without hand-managing widths.
public struct RootView: View {
    @Bindable var model: AppModel
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showingOnboarding = false
    @State private var showingSettings = false

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SessionSidebar(model: model)
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 340)
        } detail: {
            HStack(spacing: 0) {
                ConversationColumn(model: model, openSettings: { showingSettings = true })
                if model.rightSidebarVisible {
                    Divider()
                    InspectorSidebar(model: model)
                        .frame(width: 280)
                        .transition(.move(edge: .trailing))
                }
            }
        }
        .navigationTitle("FrontierAgent")
        // Keep the model's persisted preference and the split view's own state in
        // step: the menu command writes the model, the divider writes the view.
        .onChange(of: model.leftSidebarVisible) { _, visible in
            columnVisibility = visible ? .all : .detailOnly
        }
        .onChange(of: columnVisibility) { _, visibility in
            let visible = visibility != .detailOnly
            if visible != model.leftSidebarVisible { model.toggleLeftSidebar() }
        }
        .onAppear {
            columnVisibility = model.leftSidebarVisible ? .all : .detailOnly
        }
        .sheet(item: $model.pendingApprovalBinding) { request in
            ApprovalSheet(request: request, model: model)
        }
        // Driven by real @State, not `.constant(…)`. A constant binding cannot be
        // written back, so SwiftUI has no way to record that it presented — which
        // makes presentation and dismissal unreliable rather than merely
        // read-only.
        .sheet(isPresented: $showingOnboarding) {
            OnboardingSheet(model: model)
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView(model: model)
        }
        .onAppear { showingOnboarding = model.needsOnboarding }
        .onChange(of: model.needsOnboarding) { _, needed in
            showingOnboarding = needed
        }
        // The Settings menu item and ⌘, post this rather than reaching into the
        // view: the delegate owns the menu and has no handle on this state.
        .onReceive(NotificationCenter.default.publisher(for: .openSettings)) { _ in
            showingSettings = true
        }
    }
}

public extension Notification.Name {
    /// Posted by the Settings menu item (⌘,).
    static let openSettings = Notification.Name("FrontierAgent.openSettings")
}

/// `sheet(item:)` needs a settable binding; the model's approval is read-only to
/// callers, so this bridges the two without exposing a public setter.
extension AppModel {
    var pendingApprovalBinding: AgentEvent.ApprovalRequest? {
        get { pendingApproval }
        set {
            // Dismissal without an explicit answer is a rejection: leaving the
            // agent suspended forever would be worse, and silently approving
            // would be unsafe.
            if newValue == nil, pendingApproval != nil {
                respondToApproval(approved: false, feedback: "[dismissed]")
            }
        }
    }
}
