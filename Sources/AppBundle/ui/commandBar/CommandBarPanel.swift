import AppKit
import Common
import SwiftUI

/// A Spotlight-like panel: it takes keyboard input without activating Kafel, so closing it leaves focus where it was
@MainActor
final class CommandBarPanel: NSPanel, NSWindowDelegate {
    static let shared = CommandBarPanel()
    private static let size = CGSize(width: 640, height: 420)
    private var keyMonitor: Any? = nil

    private init() {
        super.init(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
            backing: .buffered,
            defer: true,
        )
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = NSHostingView(rootView: CommandBarView(model: .shared))
        delegate = self
    }

    override var canBecomeKey: Bool { true }

    func open() async {
        await CommandBarModel.shared.prepareForOpening()
        let monitor = focus.workspace.workspaceMonitor
        let screen = NSScreen.screens.getOrNil(atIndex: monitor.monitorAppKitNsScreenScreensId - 1) ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            setFrameOrigin(CGPoint(x: visible.midX - Self.size.width / 2, y: visible.maxY - Self.size.height - visible.height * 0.15))
        }
        makeKeyAndOrderFront(nil)
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let keyCode = event.keyCode
                let handled = MainActor.assumeIsolated { self?.isKeyWindow == true && self?.handle(keyCode: keyCode) == true }
                return handled ? nil : event
            }
        }
    }

    override func close() {
        orderOut(nil)
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    /// Returns true if the key was handled
    private func handle(keyCode: UInt16) -> Bool {
        let model = CommandBarModel.shared
        switch keyCode {
            case 125: model.moveSelection(by: 1) // ↓
            case 126: model.moveSelection(by: -1) // ↑
            case 48: model.acceptCompletion() // Tab
            case 36, 76: model.pickSelected() // Return, keypad Enter
            case 53: close() // Escape
            default: return false
        }
        return true
    }
}

private struct CommandBarView: View {
    @ObservedObject var model: CommandBarModel
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        let results = model.results
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "macwindow.on.rectangle").foregroundStyle(.secondary)
                ZStack(alignment: .leading) {
                    Text(model.query).foregroundColor(.clear) +
                        Text(CommandBarRanking.completion(model.query, best: results.first)).foregroundColor(.secondary)
                    TextField("Switch to a window…", text: $model.query)
                        .textFieldStyle(.plain)
                        .focused($isSearchFocused)
                }
                .font(.system(size: 22))
            }
            .padding(16)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { index, candidate in
                            CommandBarRow(candidate: candidate, isSelected: index == model.selection)
                                .id(candidate.id)
                                .contentShape(Rectangle())
                                .onTapGesture { model.pick(candidate) }
                        }
                    }
                    .padding(8)
                }
                .onChange(of: model.selection) { selection in
                    if results.indices.contains(selection) { proxy.scrollTo(results[selection].id) }
                }
            }
            if results.isEmpty {
                Text("No window matches '\(model.query)'").foregroundStyle(.secondary).padding()
            }
            Divider()
            Text("↑↓ select   ⏎ switch   ⇥ complete   esc close")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(8)
        }
        .frame(width: 640, height: 420)
        .background(.regularMaterial)
        .onChange(of: model.openCount) { _ in isSearchFocused = true }
        .onAppear { isSearchFocused = true }
    }
}

private struct CommandBarRow: View {
    let candidate: CommandBarCandidate
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            if let icon = NSRunningApplication(processIdentifier: candidate.appPid)?.icon {
                Image(nsImage: icon).resizable().frame(width: 28, height: 28)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.title.isEmpty ? candidate.appName : candidate.title).lineLimit(1)
                Text("\(candidate.appName) · workspace \(candidate.workspace) · \(candidate.monitor)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(isSelected ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 8))
    }
}
