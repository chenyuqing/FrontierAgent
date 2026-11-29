import SwiftUI
#if os(iOS)
import UIKit
#endif

struct MessageAnchor: Identifiable {
    let id: UUID
    let text: String
    var preview: String { String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80)) }
}

/// Keeps reading history independent of new replies, with a temporary message index.
struct ConversationNavigation<Content: View>: View {
    let sessionID: UUID
    let orderedIDs: [UUID]
    let anchors: [MessageAnchor]
    @ViewBuilder let content: () -> Content
    @ViewState<UUID?> private var readingID = nil
    @ViewState<CGRect> private var bounds = .zero
    @ViewState<Bool> private var awayFromLatest = false
    @ViewState<Bool> private var followingLatest = true
    @ViewState<Bool> private var railVisible = false
    @ViewState<Bool> private var dragging = false
    @ViewState<UUID?> private var previewID = nil
    @ViewState<Task<Void, Never>?> private var hideTask = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var activeID: UUID? { readingID ?? anchors.first?.id }
    var body: some View {
        GeometryReader { viewport in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        content()
                        // Keep the end target outside the lazy stack so scrollTo reaches the real end.
                        Color.clear.frame(height: 1).id("latest")
                    }
                        #if !os(iOS)
                        .background(GeometryReader { geometry in
                            Color.clear.preference(key: ConversationBounds.self, value: geometry.frame(in: .named("conversationViewport")))
                        })
                        #endif
                }
                .coordinateSpace(name: "conversationViewport")
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(anchors.isEmpty ? .top : .bottom)
                .accessibilityIdentifier("conversationScroll")
                .accessibilityValue("当前第 \(anchors.firstIndex(where: { $0.id == activeID }).map { $0 + 1 } ?? 0) 轮")
                .onPreferenceChange(ConversationMessageFrames.self) { frames in
                    readingID = ConversationReadingPosition.anchor(orderedIDs: orderedIDs, anchorIDs: anchors.map(\.id),
                        frames: frames, readingLine: 40, previous: readingID)
                }
                #if os(iOS)
                .modifier(ConversationScrollTracking { metrics in
                    guard !anchors.isEmpty else { awayFromLatest = false; followingLatest = false; return }
                    awayFromLatest = !metrics.atBottom
                    if metrics.atBottom { readingID = anchors.last?.id }
                    if metrics.userScrolling { followingLatest = metrics.atBottom; showRail() }
                    if metrics.contentChanged && followingLatest && !metrics.userScrolling { proxy.scrollTo("latest", anchor: .bottom) }
                })
                #endif
                .simultaneousGesture(DragGesture(minimumDistance: 5).onChanged { value in
                    guard abs(value.translation.height) > abs(value.translation.width) else { return }
                    dragging = true; showRail()
                }.onEnded { _ in dragging = false; scheduleHide() })
                #if !os(iOS)
                .onPreferenceChange(ConversationBounds.self) { next in
                    let moved = abs(next.minY - bounds.minY) > 0.5
                    let grew = abs(next.height - bounds.height) > 0.5
                    bounds = next
                    awayFromLatest = !anchors.isEmpty && next.maxY > viewport.size.height + 64
                    if moved && (dragging || railVisible) {
                        followingLatest = next.maxY <= viewport.size.height + 64
                        showRail()
                    }
                    if grew && !anchors.isEmpty && followingLatest && !dragging { proxy.scrollTo("latest", anchor: .bottom) }
                }
                #endif
                .onChange(of: anchors.last?.id) { old, new in
                    if old != new, new != nil { followingLatest = true; proxy.scrollTo("latest", anchor: .bottom) }
                }
                .onChange(of: orderedIDs.count) { _, _ in
                    if followingLatest && !dragging { proxy.scrollTo("latest", anchor: .bottom) }
                }
                .task(id: sessionID) {
                    hideTask?.cancel(); railVisible = false; previewID = nil; followingLatest = !anchors.isEmpty; readingID = anchors.last?.id
                    await Task.yield()
                    if !anchors.isEmpty { proxy.scrollTo("latest", anchor: .bottom) }
                }
                .overlay(alignment: .trailing) {
                    if !anchors.isEmpty {
                        HStack(spacing: 0) {
                            if let previewID, let item = anchors.first(where: { $0.id == previewID }) {
                                Text(item.preview).font(.caption).lineLimit(3).padding(10)
                                    .frame(maxWidth: min(220, viewport.size.width - 80), alignment: .leading)
                                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                                    .allowsHitTesting(false)
                            }
                            index(height: max(44, viewport.size.height - 100)) { id in
                                followingLatest = false; readingID = id; previewID = id; showRail()
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .top) }
                            }
                        }
                        .opacity(railVisible ? 1 : 0).allowsHitTesting(railVisible).accessibilityHidden(!railVisible)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: railVisible)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if awayFromLatest {
                        Button {
                            followingLatest = true; readingID = anchors.last?.id; previewID = nil; railVisible = false
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { proxy.scrollTo("latest", anchor: .bottom) }
                        } label: {
                            Image(systemName: "arrow.down").font(.system(size: 17, weight: .semibold))
                                .frame(width: 44, height: 44).background(.regularMaterial, in: Circle())
                                .overlay(Circle().stroke(.primary.opacity(0.08), lineWidth: 1))
                                .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
                        }.buttonStyle(.plain).padding(12).accessibilityLabel("回到底部").accessibilityIdentifier("jumpToLatest")
                    }
                }
                .onDisappear { hideTask?.cancel(); railVisible = false; dragging = false }
            }
        }
    }
    private func index(height: CGFloat, jump: @escaping (UUID) -> Void) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(anchors.enumerated()), id: \.element.id) { offset, item in
                        Button { jump(item.id) } label: {
                            Capsule().fill(item.id == activeID ? Color(red: 0.28, green: 0.38, blue: 1) : Color.secondary.opacity(0.35))
                                .frame(width: item.id == activeID ? 22 : 14, height: item.id == activeID ? 4 : 3)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).id("rail-" + item.id.uuidString)
                            .accessibilityLabel("第 \(offset + 1) 条消息：\(item.preview)")
                            .accessibilityValue(item.id == activeID ? "当前位置" : "")
                            .accessibilityIdentifier("messageAnchor-\(offset + 1)")
                            .help(item.preview)
                    }
                }
            }.scrollIndicators(.hidden).frame(width: 44, height: min(height, CGFloat(anchors.count) * 44))
                .simultaneousGesture(DragGesture(minimumDistance: 5).onChanged { _ in dragging = true; showRail() }.onEnded { _ in dragging = false; scheduleHide() })
                .onChange(of: activeID) { _, id in if let id { proxy.scrollTo("rail-" + id.uuidString, anchor: .center) } }
                .onChange(of: railVisible) { _, visible in if visible, let activeID { proxy.scrollTo("rail-" + activeID.uuidString, anchor: .center) } }
        }
    }
    private func showRail() { railVisible = true; scheduleHide() }
    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard !dragging else { return }
            railVisible = false; previewID = nil
        }
    }
}

/// Measure actual rows, including long replies whose user message has been recycled.
struct ConversationMessageTracking: ViewModifier {
    let id: UUID
    func body(content: Content) -> some View {
        content.background(GeometryReader { geometry in
            Color.clear.preference(key: ConversationMessageFrames.self,
                value: [id: geometry.frame(in: .named("conversationViewport"))])
        })
    }
}

private struct ConversationMessageFrames: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, next in next })
    }
}

#if os(iOS)
private struct ConversationMetrics {
    let atBottom: Bool
    let userScrolling: Bool
    let contentChanged: Bool
}
private struct ConversationScrollTracking: ViewModifier {
    var changed: (ConversationMetrics) -> Void
    @ViewState<Bool> private var userScrolling = false
    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.onScrollGeometryChange(for: ScrollGeometry.self, of: { $0 }) { old, next in
                // SwiftUI's container is already inset; normalize its offset by the top inset.
                changed(ConversationMetrics(atBottom: next.contentOffset.y + next.contentInsets.top + next.containerSize.height >= next.contentSize.height - 64,
                    userScrolling: userScrolling, contentChanged: old.contentSize != next.contentSize))
            }.onScrollPhaseChange { _, phase in
                userScrolling = phase == .tracking || phase == .interacting || phase == .decelerating
            }
        } else {
            content.background(ConversationScrollObserver(changed: changed))
        }
    }
}
private struct ConversationScrollObserver: UIViewRepresentable {
    var changed: (ConversationMetrics) -> Void
    func makeUIView(context: Context) -> ObserverView { ObserverView(changed: changed) }
    func updateUIView(_ view: ObserverView, context: Context) { view.changed = changed }
    static func dismantleUIView(_ view: ObserverView, coordinator: ()) { view.disconnect() }
    final class ObserverView: UIView {
        var changed: (ConversationMetrics) -> Void
        private weak var scroll: UIScrollView?
        private var observations: [NSKeyValueObservation] = []
        private var previousSize = CGSize.zero
        private var queued = false
        init(changed: @escaping (ConversationMetrics) -> Void) { self.changed = changed; super.init(frame: .zero); isUserInteractionEnabled = false }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func didMoveToWindow() { super.didMoveToWindow(); if window != nil { DispatchQueue.main.async { [weak self] in self?.connect() } } }
        override func layoutSubviews() { super.layoutSubviews(); connect() }
        func disconnect() { observations.removeAll(); scroll = nil }
        private func connect() {
            guard scroll == nil else { return }
            var parent = superview
            while let current = parent {
                if let found = findScroll(current) {
                    scroll = found
                    observations = [found.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in self?.enqueue() },
                                    found.observe(\.contentSize, options: [.new]) { [weak self] _, _ in self?.enqueue() },
                                    found.observe(\.bounds, options: [.new]) { [weak self] _, _ in self?.enqueue() }]
                    enqueue(); break
                }
                parent = current.superview
            }
        }
        private func findScroll(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView, scroll.bounds.width > 100 { return scroll }
            for child in view.subviews { if let found = findScroll(child) { return found } }
            return nil
        }
        private func enqueue() {
            guard !queued else { return }; queued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }; queued = false
                guard let scroll else { return }
                let changedSize = previousSize != scroll.contentSize; previousSize = scroll.contentSize
                changed(ConversationMetrics(atBottom: scroll.contentOffset.y + scroll.bounds.height - scroll.adjustedContentInset.bottom >= scroll.contentSize.height - 64,
                                userScrolling: scroll.isTracking || scroll.isDragging || scroll.isDecelerating, contentChanged: changedSize))
            }
        }
    }
}
#endif

private struct ConversationBounds: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { value = nextValue() }
}
