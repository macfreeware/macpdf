import SwiftUI

/// The left sidebar: page thumbnails and the document's bookmarks (outline).
struct SidebarView: View {
    @ObservedObject var tab: PDFTab
    let width: Double
    @State private var filterText: String = ""

    private var filteredBookmarks: [BookmarkItem] {
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return tab.bookmarks }
        return filterItems(tab.bookmarks, query: query)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Picker("", selection: $tab.sidebarMode) {
                    ForEach(SidebarMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)

                Button(action: { withAnimation(.easeInOut(duration: 0.18)) { tab.showSidebar = false } }) {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Kenar Çubuğunu Gizle (⌥⌘B)")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider()

            switch tab.sidebarMode {
            case .pages:
                ThumbnailsView(tab: tab, width: width)
            case .bookmarks:
                bookmarksList
            }
        }
        .background(.regularMaterial)
    }

    @ViewBuilder
    private var bookmarksList: some View {
        if tab.bookmarks.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "bookmark.slash")
                    .font(.system(size: 24))
                    .foregroundStyle(.tertiary)
                Text("Bu PDF'te yer imi yok")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Button("Sayfaları Göster") { tab.sidebarMode = .pages }
                    .controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                if tab.bookmarks.count > 6 {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        TextField("Yer imlerinde filtrele…", text: $filterText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                        if !filterText.isEmpty {
                            Button(action: { filterText = "" }) {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color(nsColor: .textBackgroundColor).opacity(0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                    )
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    Divider()
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if filteredBookmarks.isEmpty {
                            Text("Eşleşen yer imi bulunamadı")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .padding(.top, 20)
                                .frame(maxWidth: .infinity)
                        } else {
                            ForEach(filteredBookmarks) { item in
                                BookmarkRowView(item: item, depth: 0, onSelect: { selected in
                                    tab.goToBookmark(selected)
                                })
                            }
                        }
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 6)
                }
            }
        }
    }

    private func filterItems(_ items: [BookmarkItem], query: String) -> [BookmarkItem] {
        var matched: [BookmarkItem] = []
        for item in items {
            let childMatches = item.children.map { filterItems($0, query: query) } ?? []
            if item.title.localizedCaseInsensitiveContains(query) || !childMatches.isEmpty {
                matched.append(BookmarkItem(
                    title: item.title,
                    pageNumber: item.pageNumber,
                    outline: item.outline,
                    children: childMatches.isEmpty ? nil : childMatches
                ))
            }
        }
        return matched
    }
}

private struct BookmarkRowView: View {
    let item: BookmarkItem
    let depth: Int
    let onSelect: (BookmarkItem) -> Void

    @State private var isExpanded: Bool = true
    @State private var isHovering: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if let children = item.children, !children.isEmpty {
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            isExpanded.toggle()
                        }
                    }) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 14, height: 14)
                    }
                    .buttonStyle(.plain)
                } else {
                    Spacer()
                        .frame(width: 14)
                }

                Button(action: { onSelect(item) }) {
                    HStack(spacing: 6) {
                        Text(item.title)
                            .font(.system(size: 12.5, weight: depth == 0 ? .medium : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 4)

                        if let page = item.pageNumber {
                            Text("\(page)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isHovering ? Color.accentColor.opacity(0.14) : Color.clear)
                    )
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isHovering = hovering
                }
            }
            .padding(.leading, CGFloat(depth) * 12)

            if isExpanded, let children = item.children {
                ForEach(children) { child in
                    BookmarkRowView(item: child, depth: depth + 1, onSelect: onSelect)
                }
            }
        }
    }
}
