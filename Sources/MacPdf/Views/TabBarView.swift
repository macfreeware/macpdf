import SwiftUI

private struct TabWidthPreferenceKey: PreferenceKey {
    static var defaultValue: [UUID: CGFloat] = [:]
    static func reduce(value: inout [UUID: CGFloat], nextValue: () -> [UUID: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct TabBarView: View {
    @ObservedObject var appState: AppState

    @State private var tabWidths: [UUID: CGFloat] = [:]
    @State private var dragGrabOffsetX: CGFloat = 0
    @State private var dragDesiredMinX: CGFloat?

    private let tabSpacing: CGFloat = 6
    private let horizontalPad: CGFloat = 8

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: tabSpacing) {
                    ForEach(Array(appState.tabs.enumerated()), id: \.element.id) { index, tab in
                        let isDragged = (appState.draggingTabID == tab.id)
                        let currentOffset = isDragged ? dragOffset(forTabAt: index, id: tab.id) : 0

                        TabItemView(
                            appState: appState,
                            tab: tab,
                            tabIndex: index,
                            totalTabs: appState.tabs.count,
                            isSelected: tab.id == appState.selectedTabID,
                            isBeingDragged: isDragged
                        )
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(
                                    key: TabWidthPreferenceKey.self,
                                    value: [tab.id: geo.size.width]
                                )
                            }
                        )
                        .offset(x: currentOffset)
                        .zIndex(isDragged ? 10 : 0)
                        .animation(isDragged ? nil : .snappy(duration: 0.18), value: appState.tabs.map(\.id))
                        .gesture(
                            DragGesture(minimumDistance: 5, coordinateSpace: .named("TabStrip"))
                                .onChanged { value in
                                    handleTabDragChanged(tab: tab, currentIndex: index, value: value)
                                }
                                .onEnded { _ in
                                    handleTabDragEnded()
                                }
                        )
                    }
                }
                .padding(.horizontal, horizontalPad)
                .padding(.vertical, 4)
                .coordinateSpace(name: "TabStrip")
                .onPreferenceChange(TabWidthPreferenceKey.self) { widths in
                    tabWidths = widths
                }
            }

            Divider()
                .frame(height: 18)
                .padding(.horizontal, 4)

            Button(action: { appState.openFilePanel() }) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Yeni Sekmede PDF Aç (⌘O)")
            .padding(.trailing, 8)
        }
        .frame(height: 36)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    // MARK: - Direct Horizontal Tab Dragging (Single Tab, Zero Ghost Copy)

    private func slotMinX(forIndex index: Int) -> CGFloat {
        var x = horizontalPad
        for i in 0..<index where i < appState.tabs.count {
            let w = tabWidths[appState.tabs[i].id] ?? 130
            x += w + tabSpacing
        }
        return x
    }

    private func totalStripContentWidth() -> CGFloat {
        let count = appState.tabs.count
        guard count > 0 else { return 0 }
        let sumWidths = appState.tabs.reduce(CGFloat(0)) { acc, t in
            acc + (tabWidths[t.id] ?? 130)
        }
        return horizontalPad * 2 + sumWidths + CGFloat(max(0, count - 1)) * tabSpacing
    }

    private func dragOffset(forTabAt index: Int, id: UUID) -> CGFloat {
        guard let desiredMinX = dragDesiredMinX else { return 0 }
        return desiredMinX - slotMinX(forIndex: index)
    }

    private func handleTabDragChanged(tab: PDFTab, currentIndex: Int, value: DragGesture.Value) {
        let myWidth = tabWidths[tab.id] ?? 130

        if appState.draggingTabID != tab.id {
            appState.draggingTabID = tab.id
            appState.selectTab(tab.id)
            let initialSlotX = slotMinX(forIndex: currentIndex)
            dragGrabOffsetX = value.startLocation.x - initialSlotX
        }

        let maxMinX = max(horizontalPad, totalStripContentWidth() - horizontalPad - myWidth)
        let clampedMinX = min(maxMinX, max(horizontalPad - 4, value.location.x - dragGrabOffsetX))
        dragDesiredMinX = clampedMinX

        let draggedCenterX = clampedMinX + myWidth / 2

        guard let liveIndex = appState.tabs.firstIndex(where: { $0.id == tab.id }) else { return }

        // Check swap with left neighbor
        if liveIndex > 0 {
            let leftTab = appState.tabs[liveIndex - 1]
            let leftMinX = slotMinX(forIndex: liveIndex - 1)
            let leftWidth = tabWidths[leftTab.id] ?? 130
            let leftMidX = leftMinX + leftWidth / 2
            if draggedCenterX < leftMidX {
                appState.moveTab(fromID: tab.id, toID: leftTab.id, animated: false)
                return
            }
        }

        // Check swap with right neighbor
        if liveIndex + 1 < appState.tabs.count {
            let rightTab = appState.tabs[liveIndex + 1]
            let rightMinX = slotMinX(forIndex: liveIndex + 1)
            let rightWidth = tabWidths[rightTab.id] ?? 130
            let rightMidX = rightMinX + rightWidth / 2
            if draggedCenterX > rightMidX {
                appState.moveTab(fromID: tab.id, toID: rightTab.id, animated: false)
                return
            }
        }
    }

    private func handleTabDragEnded() {
        withAnimation(.snappy(duration: 0.16)) {
            dragDesiredMinX = nil
            appState.draggingTabID = nil
        }
    }
}

private struct TabItemView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var tab: PDFTab
    let tabIndex: Int
    let totalTabs: Int
    let isSelected: Bool
    let isBeingDragged: Bool

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: isSelected ? "doc.richtext.fill" : "doc.richtext")
                .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)

            Text(tab.title)
                .font(.system(size: 12.5, weight: isSelected ? .bold : .regular))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 190, alignment: .leading)

            if tab.hasUnsavedChanges {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 6, height: 6)
                    .help("Kaydedilmemiş değişiklikler var")
            }

            Button(action: { appState.closeTab(tab.id) }) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(isSelected ? Color.primary.opacity(0.8) : Color.secondary)
                    .frame(width: 16, height: 16)
                    .background(
                        Circle()
                            .fill(isHovering ? Color.primary.opacity(0.14) : Color.clear)
                    )
            }
            .buttonStyle(.plain)
            .opacity(isSelected || isHovering ? 1 : 0.45)
            .help("Sekmeyi Kapat (⌘W)")
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(
            ZStack {
                if isSelected {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.accentColor.opacity(0.24))
                } else if isHovering {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.07))
                } else {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor).opacity(0.01))
                }
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.accentColor.opacity(0.80) : Color.primary.opacity(isHovering ? 0.12 : 0.05),
                    lineWidth: isSelected ? 1.4 : 0.75
                )
        )
        .overlay(alignment: .bottom) {
            if isSelected {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(height: 2.5)
                    .padding(.horizontal, 8)
            }
        }
        .shadow(
            color: isBeingDragged ? Color.black.opacity(0.28) : (isSelected ? Color.accentColor.opacity(0.18) : .clear),
            radius: isBeingDragged ? 8 : 4,
            x: 0,
            y: isBeingDragged ? 2 : 1
        )
        .contentShape(Rectangle())
        .onTapGesture {
            appState.selectTab(tab.id)
        }
        .onMiddleClick { appState.closeTab(tab.id) }
        .onHover { hovering in
            isHovering = hovering
        }
        .contextMenu {
            Button("Sekmeyi Kapat") {
                appState.closeTab(tab.id)
            }

            Button("Diğer Sekmeleri Kapat") {
                appState.closeOtherTabs(keeping: tab.id)
            }
            .disabled(totalTabs <= 1)

            Button("Sağdaki Sekmeleri Kapat") {
                appState.closeTabsToTheRight(of: tab.id)
            }
            .disabled(tabIndex >= totalTabs - 1)

            Button("Soldaki Sekmeleri Kapat") {
                appState.closeTabsToTheLeft(of: tab.id)
            }
            .disabled(tabIndex <= 0)

            Button("Tüm Sekmeleri Kapat") {
                appState.closeAllTabs()
            }

            Divider()

            Button("Sekmeyi Sola Taşı") {
                appState.moveTabLeft(tab.id)
            }
            .disabled(tabIndex <= 0)

            Button("Sekmeyi Sağa Taşı") {
                appState.moveTabRight(tab.id)
            }
            .disabled(tabIndex >= totalTabs - 1)

            Divider()

            Button("İkili Görünümde Sağda Aç") {
                appState.showInSplit(tab.id)
            }

            Divider()

            TabFileMenuItems(appState: appState, url: tab.url)
        }
        .help(String(localized: "\(tab.url.path)\nSıralamayı değiştirmek için sürükleyin • Seçenekler için sağ tıklayın"))
    }
}

/// Show the file in MacExplorer (when installed) or Finder, and copy its path.
struct TabFileMenuItems: View {
    @ObservedObject var appState: AppState
    let url: URL

    var body: some View {
        if FileRevealer.isMacExplorerInstalled {
            Button {
                appState.revealInMacExplorer(url)
            } label: {
                Label("MacExplorer'da Göster", systemImage: "folder")
            }
        }

        Button {
            appState.revealInFinder(url)
        } label: {
            Label("Finder'da Göster", systemImage: "macwindow")
        }

        Button {
            appState.copyFilePath(url)
        } label: {
            Label("Dosya Yolunu Kopyala", systemImage: "text.quote")
        }
    }
}

/// Catches a middle (wheel) click on the view it covers; every other click passes through.
struct MiddleClickCatcher: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.action = action
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) { view.action = action }

    final class CatcherView: NSView {
        var action: (() -> Void)?
        private var pressed = false

        override func hitTest(_ point: NSPoint) -> NSView? {
            switch NSApp.currentEvent?.type {
            case .otherMouseDown, .otherMouseUp, .otherMouseDragged: return super.hitTest(point)
            default: return nil
            }
        }

        override func otherMouseDown(with event: NSEvent) { pressed = event.buttonNumber == 2 }

        override func otherMouseUp(with event: NSEvent) {
            let inside = bounds.contains(convert(event.locationInWindow, from: nil))
            if pressed, event.buttonNumber == 2, inside { action?() }
            pressed = false
        }
    }
}

extension View {
    /// Runs `action` when the view is clicked with the middle mouse button (the wheel).
    func onMiddleClick(_ action: @escaping () -> Void) -> some View {
        overlay(MiddleClickCatcher(action: action))
    }
}
