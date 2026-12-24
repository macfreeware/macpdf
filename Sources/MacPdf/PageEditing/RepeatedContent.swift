import AppKit
import PDFKit

/// Finds what was picked (a header, a footer, a logo) on every page, and takes it off them.
/// All pages go through one file, so the fonts and pictures they share stay shared.
@MainActor
final class RepeatedContent: ObservableObject {
    struct Hits {
        var same: Set<Int> = []
        var byPlace: Set<Int> = []
        var sameAnnotations: [PDFAnnotation] = []
    }

    enum Phase: Equatable { case scanning, ready, deleting, failed }

    @Published private(set) var phase = Phase.scanning
    @Published private(set) var progress = 0.0
    /// What was found, by page index.
    @Published private(set) var hits: [Int: Hits] = [:]

    private let pages: [PDFPage]
    private let patterns: [PageContent.Pattern]
    private let annotations: [PDFAnnotation]
    private var task: Task<Void, Never>?

    /// Passed between the main thread and the worker, never used by both at once.
    private struct Work: @unchecked Sendable {
        let document: PDFDocument
        let boxes: [(crop: CGRect, media: CGRect)]
        let patterns: [PageContent.Pattern]
    }
    private struct Read: @unchecked Sendable { let file: PDFObjectFile }
    private struct Made: @unchecked Sendable { let document: PDFDocument }
    private var work: Work?
    private var read: Read?

    init(document: PDFDocument, picked: [PageDeletion]) {
        pages = (0..<document.pageCount).compactMap { document.page(at: $0) }
        patterns = picked.flatMap { $0.content?.patterns(of: $0.elements) ?? [] }
        annotations = picked.flatMap(\.annotations)
    }

    func scan() {
        guard task == nil else { return }
        for (i, page) in pages.enumerated() {
            let same = page.annotations.filter { candidate in annotations.contains { Self.isSame($0, candidate) } }
            if !same.isEmpty { hits[i, default: Hits()].sameAnnotations = same }
        }
        guard !patterns.isEmpty else { phase = .ready; return }
        guard let document = PageContent.document(of: pages) else { phase = .failed; return }
        let work = Work(document: document, boxes: pages.map { ($0.bounds(for: .cropBox), $0.bounds(for: .mediaBox)) }, patterns: patterns)
        self.work = work
        task = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> (Read, [Int: Hits])? in
                guard let data = work.document.dataRepresentation(), let file = PDFObjectFile(data: data) else { return nil }
                let list = file.pages()
                guard list.count == work.boxes.count else { return nil }
                var hits: [Int: Hits] = [:]
                for (i, page) in list.enumerated() {
                    if Task.isCancelled { return nil }
                    autoreleasepool {
                        guard let content = PageContent(file: file, page: page, cropBox: work.boxes[i].crop, mediaBox: work.boxes[i].media) else { return }
                        var found = Hits()
                        for pattern in work.patterns {
                            found.same.formUnion(content.matches(pattern, byPlace: false))
                            found.byPlace.formUnion(content.matches(pattern, byPlace: true))
                        }
                        if !found.byPlace.isEmpty { hits[i] = found }
                    }
                    if i % 8 == 0 {
                        let share = Double(i) / Double(list.count)
                        Task { @MainActor [weak self] in self?.progress = share }
                    }
                }
                return (Read(file: file), hits)
            }.value
            guard let self, !Task.isCancelled else { return }
            guard let (read, found) = result else { self.phase = .failed; return }
            self.read = read
            for (i, hit) in found {
                self.hits[i, default: Hits()].same = hit.same
                self.hits[i, default: Hits()].byPlace = hit.byPlace
            }
            self.phase = .ready
        }
    }

    func cancel() { task?.cancel() }

    /// The chosen pages (0-based) on which something will go.
    func affected(_ chosen: [Int], byPlace: Bool) -> [Int] {
        chosen.filter { i in
            guard let hit = hits[i] else { return false }
            return !hit.sameAnnotations.isEmpty || !(byPlace ? hit.byPlace : hit.same).isEmpty
        }
    }

    /// Makes the new versions of the pages. Returns nil when that fails.
    func edited(_ chosen: [Int], byPlace: Bool) async -> [PageChange]? {
        let affected = affected(chosen, byPlace: byPlace)
        let gone = Dictionary(uniqueKeysWithValues: affected.map { ($0, byPlace ? hits[$0]!.byPlace : hits[$0]!.same) }.filter { !$0.1.isEmpty })
        var made: Made?
        phase = .deleting
        if !gone.isEmpty {
            guard let read, let work else { phase = .failed; return nil }
            made = await Task.detached(priority: .userInitiated) { () -> Made? in
                let file = read.file, list = file.pages()
                var number = file.nextNumber, objects: [Int: PDFObjectFile.NewObject] = [:]
                for (i, elements) in gone {
                    let ok = autoreleasepool { () -> Bool in
                        guard let content = PageContent(file: file, page: list[i], cropBox: work.boxes[i].crop, mediaBox: work.boxes[i].media),
                              let changes = content.changes(removing: elements, numberingFrom: &number) else { return false }
                        objects.merge(changes) { _, new in new }
                        return true
                    }
                    if !ok { return nil }
                }
                guard let document = PDFDocument(data: file.data(changing: objects)), document.pageCount == list.count else { return nil }
                return Made(document: document)
            }.value
            if made == nil { phase = .failed; return nil }
        }
        // Taken out one by one: a page belongs to one document only.
        let new = affected.map { gone[$0] == nil ? nil : made?.document.page(at: $0) }
        return zip(affected, new).map { i, page in
            PageChange(old: pages[i], new: page ?? pages[i], removed: hits[i]!.sameAnnotations)
        }
    }

    private static func isSame(_ a: PDFAnnotation, _ b: PDFAnnotation) -> Bool {
        a === b || a.type == b.type && a.contents == b.contents
            && abs(a.bounds.minX - b.bounds.minX) < 1.5 && abs(a.bounds.minY - b.bounds.minY) < 1.5
            && abs(a.bounds.width - b.bounds.width) < 1.5 && abs(a.bounds.height - b.bounds.height) < 1.5
    }

    // MARK: Finding headers and footers

    /// The parts of a page's top and bottom that come back on the pages around it, and whether
    /// some of them (page numbers) read differently there.
    static func marginContent(of index: Int, in document: PDFDocument) -> (elements: Set<Int>, varies: Bool)? {
        guard let page = document.page(at: index), let content = ObjectSelection.content(of: page) else { return nil }
        func read(_ steps: [Int]) -> [PageContent] {
            steps.compactMap { document.page(at: index + $0, in: 0..<document.pageCount) }.compactMap(ObjectSelection.content(of:))
        }
        // Left and right pages often have headers of their own, so pages of the same side are
        // looked at apart. Table cells that happen to stand at the same place come back less often.
        let sameSide = read([2, -2, 4, -4]), otherSide = read([1, -1, 3])
        let all = sameSide + otherSide
        guard !all.isEmpty else { return nil }
        func recurs(_ test: (PageContent) -> Bool) -> Bool {
            let same = sameSide.filter(test).count, total = same + otherSide.filter(test).count
            if all.count < 4 { return total * 2 >= all.count }
            return total * 4 >= all.count * 3 || sameSide.count >= 2 && same * 4 >= sameSide.count * 3
        }
        var found: Set<Int> = [], varies = false
        for group in content.marginGroups() {
            guard let pattern = content.patterns(of: group).first else { continue }
            if recurs({ !$0.matches(pattern, byPlace: false).isEmpty }) {
                found.formUnion(group)
            } else if pattern.kind == .text, group.count <= 24,
                      let box = content.outlines(of: group).first,
                      page.selection(for: box)?.string?.contains(where: \.isNumber) ?? false,
                      recurs({ !$0.matches(pattern, byPlace: true).isEmpty }) {
                found.formUnion(group)
                varies = true
            }
        }
        return found.isEmpty ? nil : (found, varies)
    }
}

private extension PDFDocument {
    func page(at index: Int, in range: Range<Int>) -> PDFPage? { range.contains(index) ? page(at: index) : nil }
}

/// One page as it was and as it is after a deletion. The page itself changes only when
/// something drawn on it went; annotations are taken off either way.
struct PageChange {
    let old: PDFPage
    let new: PDFPage
    let removed: [PDFAnnotation]
}
