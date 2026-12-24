import AppKit
import PDFKit

/// The things drawn on a PDF page (characters, pictures, lines and shapes), where they are, and
/// a way to take some of them out. PDFKit has no such editing: the page is written on its own to
/// a small PDF, its drawing instructions are read, and deleting rewrites those instructions.
/// Deleted text and pictures leave the page for good; they are not merely covered.
final class PageContent {
    enum Kind { case text, image, shape }

    /// One thing that can be selected: a character, a picture or a painted path.
    struct Element {
        let kind: Kind
        /// In page space, cut to what the clipping shows.
        let bounds: CGRect
        /// Text drawn invisibly, as over scanned pages.
        var isInvisible = false
        /// Characters on one line that follow each other share a run.
        var run = 0
        fileprivate var path: CGPath?
        fileprivate var strokeWidth: CGFloat?   // nil: filled
        fileprivate var source: Source
    }

    fileprivate enum Source {
        case glyph(show: Int, string: Int, byte: Int)
        case operation(stream: Int, range: Range<Int>, replacement: String, xobject: String?)
    }

    private(set) var elements: [Element] = []
    let pageBounds: CGRect

    private let file: PDFObjectFile
    private let page: (number: Int, dict: [String: PDFValue])

    /// The page's own instructions, or one use of a form (a drawing placed on the page).
    private struct Stream {
        let content: [UInt8]
        let resources: [String: PDFValue]
        let ownsResources: Bool
        let object: PDFValue?                               // the form
        let parent: (stream: Int, range: Range<Int>, name: String)?
        var uses: [String: Int] = [:]                       // XObject name → times drawn
    }
    private var streams: [Stream] = []

    /// A text-showing instruction (Tj, TJ, ' or ") with what is needed to write it again.
    private struct Show {
        let stream: Int
        let range: Range<Int>
        let prefix: String
        let items: [PDFValue]
        /// For each string item: the characters' bytes and the TJ number that moves as far as they do.
        var glyphs: [Int: [(bytes: Range<Int>, skip: Double)]] = [:]
        var alternateText: Int?
    }
    private var shows: [Show] = []

    /// Marked text with a separate copy of its characters (ActualText), dropped when text goes.
    private var alternateTexts: [(stream: Int, range: Range<Int>, tag: String)] = []

    // MARK: Reading

    /// The pages' own content as a new document. Annotations are left to PDFKit; only what is
    /// drawn on the page is edited here.
    static func document(of pages: [PDFPage]) -> PDFDocument? {
        let document = PDFDocument()
        for page in pages {
            guard let copy = page.copy() as? PDFPage else { return nil }
            copy.annotations.forEach(copy.removeAnnotation)
            document.insert(copy, at: document.pageCount)
        }
        return document
    }

    convenience init?(page source: PDFPage) {
        guard let data = Self.document(of: [source])?.dataRepresentation(), let file = PDFObjectFile(data: data),
              let page = file.pages().first else { return nil }
        self.init(file: file, page: page, cropBox: source.bounds(for: .cropBox), mediaBox: source.bounds(for: .mediaBox))
    }

    init?(file: PDFObjectFile, page: (number: Int, dict: [String: PDFValue]), cropBox: CGRect, mediaBox: CGRect) {
        self.file = file
        self.page = page
        pageBounds = cropBox

        var content: [UInt8] = []
        let contents = page.dict["Contents"]
        let parts = file.resolve(contents).array ?? (contents.map { [$0] } ?? [])
        for part in parts {
            guard let piece = file.streamContent(part, keep: false) else { return nil }
            content += piece
            content.append(10)
        }
        streams.append(Stream(content: content, resources: file.resolve(page.dict["Resources"]).dict ?? [:],
                              ownsResources: true, object: nil, parent: nil))
        var state = State()
        state.clip = mediaBox.intersection(pageBounds)
        read(stream: 0, state: state, depth: 0)
    }

    private struct State {
        var ctm = CGAffineTransform.identity
        var clip = CGRect.infinite
        var font: PDFFontMetrics?
        var size = 0.0, charSpace = 0.0, wordSpace = 0.0, scale = 1.0, leading = 0.0, rise = 0.0
        var mode = 0
        var lineWidth = 1.0
    }

    private var runCount = 0
    private var lastGlyph: (end: CGPoint, direction: CGVector, height: CGFloat, run: Int)?
    private static let elementLimit = 400_000

    private func font(_ value: PDFValue?) -> PDFFontMetrics {
        guard case .ref(let n, _)? = value else { return PDFFontMetrics(value, in: file) }
        if let known = file.fonts[n] { return known }
        let made = PDFFontMetrics(value, in: file)
        file.fonts[n] = made
        return made
    }

    private func resource(_ stream: Int, _ category: String, _ name: String) -> PDFValue? {
        file.resolve(streams[stream].resources[category]).dict?[name]
    }

    private func read(stream index: Int, state initial: State, depth: Int) {
        let content = streams[index].content
        var lexer = PDFLexer(content)
        var state = initial, stack: [State] = []
        var operands: [PDFValue] = [], start: Int?
        var textMatrix = CGAffineTransform.identity, lineMatrix = CGAffineTransform.identity
        var path = CGMutablePath(), clipPending = false
        var marks: [Int?] = []

        func n(_ i: Int) -> Double { i < operands.count ? operands[i].number ?? 0 : 0 }
        func point(_ i: Int) -> CGPoint { CGPoint(x: n(i), y: n(i + 1)).applying(state.ctm) }
        func matrix(_ v: [Double]) -> CGAffineTransform {
            CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
        }
        func newLine(_ x: Double, _ y: Double) {
            lineMatrix = CGAffineTransform(translationX: x, y: y).concatenating(lineMatrix)
            textMatrix = lineMatrix
        }
        func finishPath(fill: Bool, stroke: Bool, _ range: Range<Int>) {
            defer {
                if clipPending { state.clip = state.clip.intersection(path.boundingBoxOfPath) ; clipPending = false }
                path = CGMutablePath()
            }
            guard fill || stroke, !path.isEmpty else { return }
            let zoom = sqrt(abs(state.ctm.a * state.ctm.d - state.ctm.b * state.ctm.c))
            let width = max(state.lineWidth * zoom, 0.25)
            var box = path.boundingBoxOfPath
            if stroke { box = box.insetBy(dx: -width / 2, dy: -width / 2) }
            box = box.intersection(state.clip)
            guard !box.isNull, elements.count < Self.elementLimit else { return }
            elements.append(Element(kind: .shape, bounds: box, path: path.copy(), strokeWidth: fill ? nil : width,
                                    source: .operation(stream: index, range: range, replacement: "n", xobject: nil)))
        }
        func addImage(_ range: Range<Int>, name: String?) {
            let box = CGRect(x: 0, y: 0, width: 1, height: 1).applying(state.ctm).intersection(state.clip)
            guard !box.isNull, !box.isEmpty, elements.count < Self.elementLimit else { return }
            elements.append(Element(kind: .image, bounds: box, path: nil, strokeWidth: nil,
                                    source: .operation(stream: index, range: range, replacement: "", xobject: name)))
        }
        func show(_ items: [PDFValue], prefix: String, _ range: Range<Int>) {
            guard let font = state.font else { return }
            var made = Show(stream: index, range: range, prefix: prefix, items: items)
            made.alternateText = marks.last(where: { $0 != nil }) ?? nil
            for (k, item) in items.enumerated() {
                if let number = item.number {
                    let move = -number / 1000 * state.size
                    textMatrix = CGAffineTransform(translationX: font.isVertical ? 0 : move * state.scale,
                                                   y: font.isVertical ? move : 0).concatenating(textMatrix)
                    continue
                }
                guard case .string(let bytes) = item else { continue }
                var at = 0, list: [(bytes: Range<Int>, skip: Double)] = []
                while at < bytes.count {
                    let code = font.code(in: bytes, at: at)
                    let length = max(1, code.length)
                    let space = state.charSpace + (code.isSpace ? state.wordSpace : 0)
                    let advance = code.advance * state.size + space
                    addGlyph(font, code, state: state, textMatrix: textMatrix, advance: advance,
                             source: .glyph(show: shows.count, string: k, byte: list.count))
                    list.append((at..<min(at + length, bytes.count), state.size == 0 ? 0 : -advance / state.size * 1000))
                    textMatrix = CGAffineTransform(translationX: font.isVertical ? 0 : advance * state.scale,
                                                   y: font.isVertical ? advance : 0).concatenating(textMatrix)
                    at += length
                }
                made.glyphs[k] = list
            }
            shows.append(made)
        }

        while true {
            lexer.skipSpace()
            let tokenStart = lexer.pos
            guard let token = lexer.next() else { break }
            guard case .keyword(let op) = token else {
                if case .value(let v) = token {
                    if start == nil { start = tokenStart }
                    operands.append(v)
                    if operands.count > 200 { operands.removeFirst(100) }
                }
                continue
            }
            let range = (start ?? tokenStart)..<lexer.pos
            let opRange = tokenStart..<lexer.pos

            switch op {
            case "q": if stack.count < 5000 { stack.append(state) }
            case "Q": if let s = stack.popLast() { state = s }
            case "cm": if operands.count >= 6 { state.ctm = matrix((0..<6).map(n)).concatenating(state.ctm) }
            case "w": state.lineWidth = n(0)
            case "gs":
                if let name = operands.first?.name, let gs = file.resolve(resource(index, "ExtGState", name)).dict {
                    if let w = file.resolve(gs["LW"]).number { state.lineWidth = w }
                    if let f = file.resolve(gs["Font"]).array, f.count == 2 {
                        state.font = font(f[0]); state.size = file.resolve(f[1]).number ?? 0
                    }
                }

            // Paths
            case "m": path.move(to: point(0))
            case "l": if path.isEmpty { path.move(to: point(0)) } else { path.addLine(to: point(0)) }
            case "c": if !path.isEmpty { path.addCurve(to: point(4), control1: point(0), control2: point(2)) }
            case "v": if !path.isEmpty { path.addCurve(to: point(2), control1: path.currentPoint, control2: point(0)) }
            case "y": if !path.isEmpty { path.addCurve(to: point(2), control1: point(0), control2: point(2)) }
            case "h": if !path.isEmpty { path.closeSubpath() }
            case "re": path.addRect(CGRect(x: n(0), y: n(1), width: n(2), height: n(3)), transform: state.ctm)
            case "W", "W*": clipPending = true
            case "n": finishPath(fill: false, stroke: false, opRange)
            case "f", "F", "f*": finishPath(fill: true, stroke: false, opRange)
            case "S", "s": finishPath(fill: false, stroke: true, opRange)
            case "B", "B*", "b", "b*": finishPath(fill: true, stroke: true, opRange)
            case "sh":
                if !state.clip.isInfinite, !state.clip.isNull, !state.clip.isEmpty {
                    elements.append(Element(kind: .shape, bounds: state.clip, path: CGPath(rect: state.clip, transform: nil),
                                            strokeWidth: nil, source: .operation(stream: index, range: range, replacement: "", xobject: nil)))
                }

            // Pictures and forms
            case "BI":
                let end = Self.endOfInlineImage(content, from: lexer.pos)
                addImage(tokenStart..<end, name: nil)
                lexer.pos = end
            case "Do":
                guard let name = operands.last?.name, let object = resource(index, "XObject", name),
                      let dict = file.resolve(object).dict else { break }
                streams[index].uses[name, default: 0] += 1
                if file.resolve(dict["Subtype"]).name == "Image" {
                    addImage(range, name: name)
                } else if depth < 12, streams.count < 5000, let inner = file.streamContent(object) {
                    var next = state
                    if let m = file.resolve(dict["Matrix"]).array, m.count == 6 {
                        next.ctm = matrix(m.map { file.resolve($0).number ?? 0 }).concatenating(state.ctm)
                    }
                    if let b = file.resolve(dict["BBox"]).array?.map({ file.resolve($0).number ?? 0 }), b.count == 4 {
                        let box = CGRect(x: min(b[0], b[2]), y: min(b[1], b[3]), width: abs(b[2] - b[0]), height: abs(b[3] - b[1]))
                        next.clip = next.clip.intersection(box.applying(next.ctm))
                    }
                    let own = file.resolve(dict["Resources"]).dict
                    streams.append(Stream(content: inner, resources: own ?? streams[index].resources,
                                          ownsResources: own != nil, object: object, parent: (index, range, name)))
                    read(stream: streams.count - 1, state: next, depth: depth + 1)
                }

            // Text
            case "BT": textMatrix = .identity; lineMatrix = .identity
            case "Tf":
                if let name = operands.first?.name { state.font = font(resource(index, "Font", name)); state.size = n(1) }
            case "Tc": state.charSpace = n(0)
            case "Tw": state.wordSpace = n(0)
            case "Tz": state.scale = n(0) / 100
            case "TL": state.leading = n(0)
            case "Ts": state.rise = n(0)
            case "Tr": state.mode = Int(n(0))
            case "Td": newLine(n(0), n(1))
            case "TD": state.leading = -n(1); newLine(n(0), n(1))
            case "Tm": if operands.count >= 6 { lineMatrix = matrix((0..<6).map(n)); textMatrix = lineMatrix }
            case "T*": newLine(0, -state.leading)
            case "Tj": if let s = operands.last { show([s], prefix: "", range) }
            case "TJ": if let list = operands.last?.array { show(list, prefix: "", range) }
            case "'":
                newLine(0, -state.leading)
                if let s = operands.last { show([s], prefix: "T* ", range) }
            case "\"":
                guard operands.count >= 3 else { break }
                state.wordSpace = n(0); state.charSpace = n(1)
                newLine(0, -state.leading)
                show([operands[2]], prefix: "\(PDFValue.text(n(0))) Tw \(PDFValue.text(n(1))) Tc T* ", range)

            // Marked content
            case "BMC": marks.append(nil)
            case "BDC":
                var mark: Int?
                if operands.count >= 2, let tag = operands[0].name {
                    let properties = operands[1].name.map { file.resolve(resource(index, "Properties", $0)) } ?? operands[1]
                    if properties.dict?["ActualText"] != nil {
                        mark = alternateTexts.count
                        alternateTexts.append((index, range, tag))
                    }
                }
                marks.append(mark)
            case "EMC": _ = marks.popLast()
            default: break
            }
            operands.removeAll(keepingCapacity: true)
            start = nil
        }
    }

    private func addGlyph(_ font: PDFFontMetrics, _ code: PDFFontMetrics.Code, state: State,
                          textMatrix: CGAffineTransform, advance: Double, source: Source) {
        guard elements.count < Self.elementLimit else { return }
        let toPage = CGAffineTransform(a: state.size * state.scale, b: 0, c: 0, d: state.size, tx: 0, ty: state.rise)
            .concatenating(textMatrix).concatenating(state.ctm)
        let box = font.isVertical
            ? CGRect(x: -0.5, y: min(0, code.advance), width: 1, height: abs(code.advance))
            : CGRect(x: 0, y: font.descent, width: code.advance, height: font.ascent - font.descent)
        let bounds = box.applying(toPage)

        // Whether this character goes on from the one before it on the same line.
        let origin = CGPoint.zero.applying(toPage)
        let along = CGPoint(x: font.isVertical ? 0 : 1, y: font.isVertical ? -1 : 0).applying(toPage)
        let up = CGPoint(x: font.isVertical ? 1 : 0, y: font.isVertical ? 0 : 1).applying(toPage)
        let height = max(hypot(up.x - origin.x, up.y - origin.y), 0.01)
        let length = max(hypot(along.x - origin.x, along.y - origin.y), 0.01)
        let direction = CGVector(dx: (along.x - origin.x) / length, dy: (along.y - origin.y) / length)
        var continues = false
        if let last = lastGlyph, direction.dx * last.direction.dx + direction.dy * last.direction.dy > 0.99 {
            let gap = CGVector(dx: origin.x - last.end.x, dy: origin.y - last.end.y)
            let ahead = gap.dx * direction.dx + gap.dy * direction.dy
            let aside = abs(gap.dx * direction.dy - gap.dy * direction.dx)
            continues = aside < 0.5 * max(height, last.height) && ahead > -0.6 * height && ahead < 1.2 * height
        }
        // A very wide blank is a column gap, not a space between words.
        let isGap = code.isSpace && bounds.width > 1.8 * height
        if !continues || isGap { runCount += 1 }
        let step = CGAffineTransform(translationX: font.isVertical ? 0 : advance * state.scale, y: font.isVertical ? advance : 0)
        let end = CGPoint(x: 0, y: state.rise).applying(step.concatenating(textMatrix).concatenating(state.ctm))
        lastGlyph = isGap ? nil : (end, direction, height, runCount)

        let shown = bounds.intersection(state.clip)
        guard !shown.isNull else { return }
        elements.append(Element(kind: .text, bounds: shown, isInvisible: state.mode == 3 || state.mode == 7, run: runCount,
                                path: nil, strokeWidth: nil, source: source))
    }

    /// Inline picture data has no length: it ends at "EI" between blanks, followed by plain text.
    private static func endOfInlineImage(_ bytes: [UInt8], from start: Int) -> Int {
        var lexer = PDFLexer(bytes, at: start)
        while let token = lexer.next() {
            if case .keyword("ID") = token { break }
        }
        var i = lexer.pos + 1
        while i + 2 < bytes.count {
            if bytes[i] == 0x45, bytes[i + 1] == 0x49, PDFLexer.isSpace(bytes[i - 1]), PDFLexer.isSpace(bytes[i + 2]) {
                let after = bytes[(i + 2)..<min(i + 14, bytes.count)]
                if after.allSatisfy({ ($0 >= 0x20 && $0 < 0x7F) || PDFLexer.isSpace($0) }) { return i + 2 }
            }
            i += 1
        }
        return bytes.count
    }

    // MARK: Finding

    /// What a click at a point selects: the topmost picture or shape there, or the line of text.
    /// Backgrounds as large as the page are found only where nothing else is.
    func elements(at point: CGPoint, tolerance: CGFloat) -> Set<Int> {
        let pageArea = pageBounds.width * pageBounds.height
        var background: Int?
        for i in elements.indices.reversed() {
            let e = elements[i]
            guard !e.isInvisible, e.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { continue }
            switch e.kind {
            case .text:
                guard e.bounds.contains(point) else { continue }
                return Set(elements.indices.filter { elements[$0].kind == .text && elements[$0].run == e.run })
            case .image:
                guard e.bounds.contains(point) else { continue }
            case .shape:
                guard let path = e.path else { continue }
                if let width = e.strokeWidth {
                    let near = path.copy(strokingWithWidth: width + 2 * tolerance, lineCap: .round, lineJoin: .round, miterLimit: 1)
                    guard near.contains(point) else { continue }
                } else if min(e.bounds.width, e.bounds.height) > 2 * tolerance {
                    guard path.contains(point) else { continue }
                }
            }
            if e.bounds.width * e.bounds.height > 0.85 * pageArea {
                if background == nil { background = i }
                continue
            }
            return withHiddenText(i)
        }
        return background.map(withHiddenText) ?? []
    }

    /// A scanned page's recognized text goes with its picture; it would be left behind unseen.
    private func withHiddenText(_ index: Int) -> Set<Int> {
        var found: Set<Int> = [index]
        if elements[index].kind == .image {
            let area = elements[index].bounds
            for (i, e) in elements.enumerated() where e.isInvisible && area.contains(CGPoint(x: e.bounds.midX, y: e.bounds.midY)) {
                found.insert(i)
            }
        }
        return found
    }

    /// Everything that lies inside a frame: characters by their middle, the rest entirely.
    func elements(in rect: CGRect) -> Set<Int> {
        Set(elements.indices.filter {
            let b = elements[$0].bounds
            return elements[$0].kind == .text ? rect.contains(CGPoint(x: b.midX, y: b.midY)) : rect.contains(b)
        })
    }

    /// The characters under selected text, given the boxes of its lines.
    func characters(in lines: [CGRect]) -> Set<Int> {
        Set(elements.indices.filter { i in
            guard elements[i].kind == .text else { return false }
            let b = elements[i].bounds
            return lines.contains { $0.contains(CGPoint(x: b.midX, y: b.midY)) }
        })
    }

    /// Boxes to draw around a selection: one for each line of text, picture and shape.
    func outlines(of selected: Set<Int>) -> [CGRect] {
        var runs: [Int: CGRect] = [:], others: [CGRect] = []
        for i in selected where elements.indices.contains(i) && !elements[i].isInvisible {
            let e = elements[i]
            if e.kind == .text { runs[e.run] = (runs[e.run] ?? .null).union(e.bounds) } else { others.append(e.bounds) }
        }
        return Array(runs.values) + others
    }

    // MARK: Recurring content

    /// Something picked on one page, described so that it can be found on others: by its
    /// distance from the left and from the nearer of the top and bottom edges.
    struct Pattern {
        let kind: Kind
        let place: CGRect
        let fromTop: Bool
        /// Characters: their codes and places. Pictures and shapes: empty.
        var codes: [[UInt8]] = []
        var places: [CGRect] = []
        var isWholeRun = true
        /// Pictures: size in pixels and length of the data.
        var picture: [Int] = []
    }

    /// Measures a box from the page's left and top (or bottom) edge.
    private func relative(_ box: CGRect, fromTop: Bool) -> CGRect {
        box.offsetBy(dx: -pageBounds.minX, dy: fromTop ? -pageBounds.maxY : -pageBounds.minY)
    }

    private lazy var runs: [Int: [Int]] = Dictionary(grouping: elements.indices.filter { elements[$0].kind == .text }) { elements[$0].run }

    private func code(_ index: Int) -> [UInt8] {
        guard case .glyph(let show, let string, let byte) = elements[index].source,
              case .string(let bytes) = shows[show].items[string], let glyph = shows[show].glyphs[string]?[byte] else { return [] }
        return Array(bytes[glyph.bytes])
    }

    private func picture(_ index: Int) -> [Int] {
        guard case .operation(let stream, let range, _, let name) = elements[index].source else { return [] }
        guard let name, let dict = file.resolve(resource(stream, "XObject", name)).dict else { return [range.count] }
        return ["Width", "Height"].map { file.resolve(dict[$0]).int ?? 0 }
    }

    private lazy var runBoxes: [Int: CGRect] = runs.mapValues(box)

    private func box(_ indices: [Int]) -> CGRect { indices.reduce(CGRect.null) { $0.union(elements[$1].bounds) } }

    /// Splits picked elements into lines of text, pictures and shapes and describes each.
    func patterns(of picked: Set<Int>) -> [Pattern] {
        var made: [Pattern] = []
        let valid = picked.filter { elements.indices.contains($0) }.sorted()
        for (run, indices) in Dictionary(grouping: valid.filter { elements[$0].kind == .text }, by: { elements[$0].run }) {
            let area = box(indices), fromTop = area.midY > pageBounds.midY
            made.append(Pattern(kind: .text, place: relative(area, fromTop: fromTop), fromTop: fromTop,
                                codes: indices.map(code), places: indices.map { relative(elements[$0].bounds, fromTop: fromTop) },
                                isWholeRun: indices.count == runs[run]?.count))
        }
        for i in valid where elements[i].kind != .text {
            let area = elements[i].bounds, fromTop = area.midY > pageBounds.midY
            made.append(Pattern(kind: elements[i].kind, place: relative(area, fromTop: fromTop), fromTop: fromTop,
                                picture: elements[i].kind == .image ? picture(i) : []))
        }
        return made
    }

    private static func near(_ a: CGRect, _ b: CGRect, _ tolerance: CGFloat = 1.5) -> Bool {
        abs(a.minX - b.minX) < tolerance && abs(a.minY - b.minY) < tolerance
            && abs(a.maxX - b.maxX) < tolerance && abs(a.maxY - b.maxY) < tolerance
    }

    /// The elements of this page that a pattern stands for. With `byPlace`, a line of text (or a
    /// picture) at the same place counts even when it reads differently, as page numbers do.
    func matches(_ pattern: Pattern, byPlace: Bool) -> Set<Int> {
        guard pattern.kind == .text else {
            return Set(elements.indices.filter {
                elements[$0].kind == pattern.kind && Self.near(relative(elements[$0].bounds, fromTop: pattern.fromTop), pattern.place)
                    && (byPlace || pattern.kind != .image || picture($0) == pattern.picture)
            })
        }
        let count = pattern.codes.count
        var found: Set<Int> = []
        for (number, run) in runs {
            let area = relative(runBoxes[number]!, fromTop: pattern.fromTop)
            guard abs(area.midY - pattern.place.midY) < 3 else { continue }
            if run.count >= count, !pattern.isWholeRun || run.count == count {
                for start in 0...(run.count - count) where (0..<count).allSatisfy({
                    Self.near(relative(elements[run[start + $0]].bounds, fromTop: pattern.fromTop), pattern.places[$0])
                        && code(run[start + $0]) == pattern.codes[$0]
                }) { found.formUnion(run[start..<(start + count)]) }
            }
            if byPlace, abs(area.height - pattern.place.height) < 0.15 * pattern.place.height,
               abs(area.minX - pattern.place.minX) < 2 || abs(area.maxX - pattern.place.maxX) < 2 || abs(area.midX - pattern.place.midX) < 6 {
                found.formUnion(run)
            }
        }
        return found
    }

    /// Lines of text, pictures and shapes that lie wholly in the top or bottom part of the page.
    /// What cannot be seen there is left out: nobody could tell that it goes too.
    func marginGroups(part: CGFloat = 0.14) -> [Set<Int>] {
        let height = pageBounds.height * part
        func inMargin(_ b: CGRect) -> Bool { b.minY > pageBounds.maxY - height || b.maxY < pageBounds.minY + height }
        func isVisible(_ b: CGRect) -> Bool { max(b.width, b.height) > 2 }
        return runs.filter { inMargin(runBoxes[$0.key]!) && isVisible(runBoxes[$0.key]!) && !elements[$0.value[0]].isInvisible }.map { Set($0.value) }
            + elements.indices.filter { elements[$0].kind != .text && inMargin(elements[$0].bounds) && isVisible(elements[$0].bounds) }.map { [$0] }
    }

    // MARK: Deleting

    /// A copy of the page without the given elements; nil when it cannot be made.
    func page(removing removed: Set<Int>) -> PDFPage? {
        var number = file.nextNumber
        guard let objects = changes(removing: removed, numberingFrom: &number),
              let edited = PDFDocument(data: file.data(changing: objects)), edited.pageCount == 1 else { return nil }
        return edited.page(at: 0)
    }

    /// The new and changed objects that take the given elements off this page of its file.
    func changes(removing removed: Set<Int>, numberingFrom number: inout Int) -> [Int: PDFObjectFile.NewObject]? {
        var edits: [Int: [(range: Range<Int>, text: [UInt8])]] = [:]
        var droppedUses: [Int: [String: Int]] = [:]
        var glyphs: [Int: Set<[Int]>] = [:]

        for i in removed where elements.indices.contains(i) {
            switch elements[i].source {
            case .glyph(let show, let string, let byte): glyphs[show, default: []].insert([string, byte])
            case .operation(let stream, let range, let replacement, let name):
                edits[stream, default: []].append((range, Array(replacement.utf8)))
                if let name { droppedUses[stream, default: [:]][name, default: 0] += 1 }
            }
        }
        var strippedMarks: Set<Int> = []
        for (index, gone) in glyphs {
            let show = shows[index]
            edits[show.stream, default: []].append((show.range, rewritten(show, without: gone)))
            if let mark = show.alternateText, strippedMarks.insert(mark).inserted {
                let text = alternateTexts[mark]
                var out: [UInt8] = []
                PDFValue.name(text.tag).write(into: &out)
                edits[text.stream, default: []].append((text.range, out + Array(" BMC".utf8)))
            }
        }
        guard !edits.isEmpty else { return nil }

        // Changed forms are written as new objects, innermost first, so other uses stay as they are.
        var objects: [Int: PDFObjectFile.NewObject] = [:]
        var addedForms: [Int: [String: PDFValue]] = [:]
        for index in streams.indices.reversed() {
            guard let changes = edits[index] else { continue }
            let stream = streams[index]
            guard let content = Self.apply(changes, to: stream.content) else { return nil }
            var resources = stream.resources
            var forms = file.resolve(resources["XObject"]).dict ?? [:]
            for (name, count) in droppedUses[index] ?? [:] where count >= stream.uses[name] ?? 0 {
                // Streams without their own resources use these too.
                let shared = streams.indices.contains { $0 != index && !streams[$0].ownsResources && streams[$0].uses[name] != nil }
                if !shared, stream.ownsResources { forms[name] = nil }
            }
            forms.merge(addedForms[index] ?? [:]) { _, new in new }
            resources["XObject"] = forms.isEmpty ? nil : .dict(forms)

            if let parent = stream.parent {
                guard var dict = file.resolve(stream.object).dict else { return nil }
                dict["Resources"] = .dict(resources)
                objects[number] = .stream(dict, content)
                let name = "MacPdf\(number)"
                addedForms[parent.stream, default: [:]][name] = .ref(number, 0)
                edits[parent.stream, default: []].append((parent.range, Array("/\(name) Do".utf8)))
                droppedUses[parent.stream, default: [:]][parent.name, default: 0] += 1
                number += 1
            } else {
                objects[number] = .stream([:], content)
                var dict = page.dict
                dict["Contents"] = .ref(number, 0)
                dict["Resources"] = .dict(resources)
                objects[page.number] = .value(.dict(dict))
                number += 1
            }
        }
        return objects
    }

    /// The instruction without some characters; the gap they leave keeps the rest in place.
    private func rewritten(_ show: Show, without gone: Set<[Int]>) -> [UInt8] {
        var items: [PDFValue] = []
        var gap = 0.0
        func flush() { if gap != 0 { items.append(.number(gap)); gap = 0 } }
        for (k, item) in show.items.enumerated() {
            if let number = item.number { gap += number; continue }
            guard case .string(let bytes) = item, let list = show.glyphs[k] else { continue }
            var kept: [UInt8] = []
            for (g, glyph) in list.enumerated() {
                if gone.contains([k, g]) {
                    if !kept.isEmpty { flush(); items.append(.string(kept)); kept = [] }
                    gap += glyph.skip
                } else {
                    if kept.isEmpty { flush() }
                    kept += bytes[glyph.bytes]
                }
            }
            if !kept.isEmpty { items.append(.string(kept)) }
        }
        flush()
        var out = Array(show.prefix.utf8)
        PDFValue.array(items).write(into: &out)
        return out + Array(" TJ".utf8)
    }

    private static func apply(_ edits: [(range: Range<Int>, text: [UInt8])], to content: [UInt8]) -> [UInt8]? {
        var out: [UInt8] = [], at = 0
        out.reserveCapacity(content.count)
        for edit in edits.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            guard edit.range.lowerBound >= at, edit.range.upperBound <= content.count else { return nil }
            out += content[at..<edit.range.lowerBound]
            out.append(32)
            out += edit.text
            out.append(32)
            at = edit.range.upperBound
        }
        return out + content[at...]
    }
}
