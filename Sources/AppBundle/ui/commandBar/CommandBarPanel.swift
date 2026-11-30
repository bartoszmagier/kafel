import AppKit
import Common
import SwiftUI

/// A Spotlight-like panel: it takes keyboard input without activating Kafel, so closing it leaves focus where it was
@MainActor
final class CommandBarPanel: NSPanel, NSWindowDelegate {
    static let shared = CommandBarPanel()
    private static let size = CGSize(width: 640, height: 420)
    /// The system radius of a window with a titlebar and no toolbar
    static let cornerRadius: CGFloat = 16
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
        let hostingView = NSHostingView(rootView: CommandBarView(model: .shared))
        hostingView.sizingOptions = []
        if #available(macOS 13.3, *) {
            // The titlebar is hidden, but its safe area would still push the content down
            hostingView.safeAreaRegions = []
        }
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = Self.cornerRadius
            glass.contentView = hostingView
            isOpaque = false
            backgroundColor = .clear
            contentView = glass
        } else {
            contentView = hostingView
        }
        // contentRect excludes the titlebar, so the frame would grow by its height
        setFrame(NSRect(origin: .zero, size: Self.size), display: false)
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

    var body: some View {
        CommandBarContent(
            query: $model.query,
            results: model.results,
            selection: model.selection,
            focusTrigger: model.openCount,
            onPick: model.pick,
        )
    }
}

private struct CommandBarContent: View {
    @Binding var query: String
    let results: [CommandBarCandidate]
    let selection: Int
    let focusTrigger: Int
    let onPick: (CommandBarCandidate) -> Void
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                ZStack(alignment: .leading) {
                    Text(query).foregroundColor(.clear) +
                        Text(CommandBarRanking.completion(query, best: results.first)).foregroundColor(.secondary)
                    TextField("Switch to a window", text: $query)
                        .textFieldStyle(.plain)
                        .focused($isSearchFocused)
                }
                .font(.title)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            Divider()
            if results.isEmpty {
                Text("No window matches “\(query)”")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            Text(query.isEmpty ? "Recent" : "Windows")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .padding(.top, 4)
                                .padding(.bottom, 6)
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, candidate in
                                CommandBarRow(candidate: candidate, isSelected: index == selection)
                                    .id(candidate.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture { onPick(candidate) }
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: selection) { selection in
                        if results.indices.contains(selection) { proxy.scrollTo(results[selection].id) }
                    }
                }
            }
            Divider()
            HStack(spacing: 16) {
                hint("↑↓", "Select")
                hint("⏎", "Switch")
                hint("⇥", "Complete")
                hint("esc", "Close")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if #available(macOS 26.0, *) {
                // Liquid Glass comes from the panel's NSGlassEffectView
            } else {
                Rectangle().fill(.regularMaterial)
            }
        }
        .onChange(of: focusTrigger) { _ in isSearchFocused = true }
        .onAppear { isSearchFocused = true }
    }

    private func hint(_ key: String, _ action: String) -> some View {
        HStack(spacing: 4) {
            Text(key).fontWeight(.semibold)
            Text(action)
        }
    }
}

private struct CommandBarRow: View {
    let candidate: CommandBarCandidate
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            if let icon = NSRunningApplication(processIdentifier: candidate.appPid)?.icon {
                Image(nsImage: icon).resizable().frame(width: 32, height: 32)
            } else {
                Image(systemName: "macwindow").font(.title2).frame(width: 32, height: 32)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.title.isEmpty ? candidate.appName : candidate.title).lineLimit(1)
                Text("\(candidate.appName) · Workspace \(candidate.workspace) · \(candidate.monitor)")
                    .font(.subheadline)
                    .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor).opacity(0.8) : .secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : .primary)
        .padding(.horizontal, 10)
        .frame(minHeight: 48)
        // Concentric with the panel: its corner radius minus the list's 8pt padding
        .background(isSelected ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: RoundedRectangle(cornerRadius: CommandBarPanel.cornerRadius - 8))
    }
}
