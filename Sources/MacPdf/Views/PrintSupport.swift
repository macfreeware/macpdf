import AppKit
import PDFKit

/// How pages are sized on the paper when printing; chosen in the print panel, remembered.
@MainActor
final class PrintScaleOptions: NSObject {
    enum Mode: Int { case percent = 0, fitWhole = 1, fillPaper = 2 }

    private let ud = UserDefaults.standard
    private enum Keys {
        static let mode = "MacPdf.print.scaleMode"
        static let percent = "MacPdf.print.scalePercent"
        static let autoRotate = "MacPdf.print.autoRotate"
    }

    static let percentRange = 1.0...400.0

    @objc dynamic var modeRaw: Int { didSet { ud.set(modeRaw, forKey: Keys.mode) } }
    @objc dynamic var percent: Double { didSet { ud.set(percent, forKey: Keys.percent) } }
    @objc dynamic var autoRotate: Bool { didSet { ud.set(autoRotate, forKey: Keys.autoRotate) } }

    var mode: Mode { Mode(rawValue: modeRaw) ?? .fitWhole }

    override init() {
        // By default every page is fitted to the paper, as before this option existed.
        modeRaw = ud.object(forKey: Keys.mode) as? Int ?? Mode.fitWhole.rawValue
        let saved = ud.object(forKey: Keys.percent) as? Double ?? 100
        percent = min(max(saved, Self.percentRange.lowerBound), Self.percentRange.upperBound)
        autoRotate = ud.object(forKey: Keys.autoRotate) as? Bool ?? true
        super.init()
    }
}

/// Draws one PDF page per printed sheet, with the scale and rotation from `PrintScaleOptions`.
/// The print panel redraws its preview whenever the options change.
final class PDFPrintView: NSView {
    private let document: PDFDocument
    private let options: PrintScaleOptions

    init(document: PDFDocument, options: PrintScaleOptions) {
        self.document = document
        self.options = options
        super.init(frame: NSRect(x: 0, y: 0, width: 612, height: 792))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { false }

    private var printInfo: NSPrintInfo { NSPrintOperation.current?.printInfo ?? NSPrintInfo.shared }

    /// Each sheet is a paper-sized slot; sheet 1 is the topmost.
    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        let paper = printInfo.paperSize
        let count = max(document.pageCount, 1)
        setFrameSize(NSSize(width: paper.width, height: paper.height * CGFloat(count)))
        range.pointee = NSRange(location: 1, length: document.pageCount)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        let paper = printInfo.paperSize
        let count = max(document.pageCount, 1)
        return NSRect(x: 0, y: paper.height * CGFloat(count - page), width: paper.width, height: paper.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let operation = NSPrintOperation.current,
              let context = NSGraphicsContext.current?.cgContext else { return }
        let sheet = operation.currentPage
        guard let page = document.page(at: sheet - 1) else { return }
        let slot = rectForPage(sheet)
        // The part of the paper the printer can mark, in this sheet's slot.
        let imageable = printInfo.imageablePageBounds.offsetBy(dx: slot.minX, dy: slot.minY)
        let (mode, percent, autoRotate) = MainActor.assumeIsolated {
            (options.mode, options.percent, options.autoRotate)
        }
        Self.draw(page, in: imageable, clip: slot, mode: mode, percent: percent,
                  autoRotate: autoRotate, context: context)
    }

    static func draw(_ page: PDFPage, in area: NSRect, clip: NSRect, mode: PrintScaleOptions.Mode,
                     percent: Double, autoRotate: Bool, context: CGContext) {
        // The page as it appears on screen: crop box, turned by the page's own rotation.
        let box = page.bounds(for: .cropBox)
        let pageTurn = ((page.rotation % 360) + 360) % 360
        var size = (pageTurn == 90 || pageTurn == 270) ? NSSize(width: box.height, height: box.width) : box.size
        // Turn a landscape page on portrait paper (and the other way round) when asked.
        var extraTurn: CGFloat = 0
        if autoRotate, (size.width > size.height) != (area.width > area.height), size.width != size.height {
            // A page the user turned to the left is turned back; any other goes counterclockwise.
            extraTurn = pageTurn == 270 ? -.pi / 2 : .pi / 2
            size = NSSize(width: size.height, height: size.width)
        }
        guard size.width > 0, size.height > 0 else { return }

        let scale: CGFloat
        switch mode {
        case .percent: scale = CGFloat(percent) / 100
        case .fitWhole: scale = min(area.width / size.width, area.height / size.height)
        case .fillPaper: scale = max(area.width / size.width, area.height / size.height)
        }

        context.saveGState()
        context.clip(to: mode == .fitWhole ? area : clip)
        context.translateBy(x: area.midX, y: area.midY)
        context.scaleBy(x: scale, y: scale)
        context.rotate(by: extraTurn)
        // The upright page, centred on the origin. draw(with:to:) applies the page's own rotation
        // and draws the box as an upright rectangle starting at 0,0.
        let upright = pageTurn == 90 || pageTurn == 270 ? NSSize(width: box.height, height: box.width) : box.size
        context.translateBy(x: -upright.width / 2, y: -upright.height / 2)
        page.draw(with: .cropBox, to: context)
        context.restoreGState()
    }
}

/// The "Scale" section of the print panel.
@MainActor
final class PrintScaleAccessory: NSViewController, NSPrintPanelAccessorizing {
    @objc let options: PrintScaleOptions

    private let autoRotateBox = NSButton(checkboxWithTitle: String(localized: "Otomatik Döndür"), target: nil, action: nil)
    private let percentRadio = NSButton(radioButtonWithTitle: String(localized: "Ölçek:"), target: nil, action: nil)
    private let fitRadio = NSButton(radioButtonWithTitle: String(localized: "Ölçekleyerek Sığdır:"), target: nil, action: nil)
    private let wholeRadio = NSButton(radioButtonWithTitle: String(localized: "Tüm Görüntüyü Yazdır"), target: nil, action: nil)
    private let fillRadio = NSButton(radioButtonWithTitle: String(localized: "Tüm Kâğıdı Doldur"), target: nil, action: nil)
    private let percentField = NSTextField()
    private let percentStepper = NSStepper()

    init(options: PrintScaleOptions) {
        self.options = options
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Ölçek")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        for button in [autoRotateBox, percentRadio, fitRadio, wholeRadio, fillRadio] {
            button.target = self
        }
        autoRotateBox.action = #selector(autoRotateChanged)
        percentRadio.action = #selector(modeChanged(_:))
        fitRadio.action = #selector(modeChanged(_:))
        wholeRadio.action = #selector(fitKindChanged(_:))
        fillRadio.action = #selector(fitKindChanged(_:))

        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.minimum = NSNumber(value: PrintScaleOptions.percentRange.lowerBound)
        formatter.maximum = NSNumber(value: PrintScaleOptions.percentRange.upperBound)
        formatter.allowsFloats = false
        percentField.formatter = formatter
        percentField.alignment = .right
        percentField.target = self
        percentField.action = #selector(percentTyped)
        percentField.widthAnchor.constraint(equalToConstant: 56).isActive = true

        percentStepper.minValue = PrintScaleOptions.percentRange.lowerBound
        percentStepper.maxValue = PrintScaleOptions.percentRange.upperBound
        percentStepper.increment = 5
        percentStepper.valueWraps = false
        percentStepper.target = self
        percentStepper.action = #selector(percentStepped)

        let percentSign = NSTextField(labelWithString: "%")
        let percentRow = NSStackView(views: [percentRadio, percentSign, percentField, percentStepper])
        percentRow.spacing = 6
        let fitKinds = NSStackView(views: [wholeRadio, fillRadio])
        fitKinds.orientation = .vertical
        fitKinds.alignment = .leading
        fitKinds.spacing = 4
        let fitRow = NSStackView(views: [fitRadio, fitKinds])
        fitRow.alignment = .top
        fitRow.spacing = 8

        let stack = NSStackView(views: [autoRotateBox, percentRow, fitRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 20, bottom: 12, right: 20)
        view = stack
        refresh()
    }

    private func refresh() {
        autoRotateBox.state = options.autoRotate ? .on : .off
        let isPercent = options.mode == .percent
        percentRadio.state = isPercent ? .on : .off
        fitRadio.state = isPercent ? .off : .on
        wholeRadio.state = options.mode == .fillPaper ? .off : .on
        fillRadio.state = options.mode == .fillPaper ? .on : .off
        wholeRadio.isEnabled = !isPercent
        fillRadio.isEnabled = !isPercent
        percentField.isEnabled = isPercent
        percentStepper.isEnabled = isPercent
        percentField.integerValue = Int(options.percent.rounded())
        percentStepper.doubleValue = options.percent
    }

    @objc private func autoRotateChanged() {
        options.autoRotate = autoRotateBox.state == .on
        refresh()
    }

    @objc private func modeChanged(_ sender: NSButton) {
        if sender === percentRadio {
            options.modeRaw = PrintScaleOptions.Mode.percent.rawValue
        } else {
            options.modeRaw = (fillRadio.state == .on ? PrintScaleOptions.Mode.fillPaper : .fitWhole).rawValue
        }
        refresh()
    }

    @objc private func fitKindChanged(_ sender: NSButton) {
        options.modeRaw = (sender === fillRadio ? PrintScaleOptions.Mode.fillPaper : .fitWhole).rawValue
        refresh()
    }

    @objc private func percentTyped() {
        let value = percentField.doubleValue
        guard value > 0 else { refresh(); return }
        options.percent = min(max(value, PrintScaleOptions.percentRange.lowerBound), PrintScaleOptions.percentRange.upperBound)
        options.modeRaw = PrintScaleOptions.Mode.percent.rawValue
        refresh()
    }

    @objc private func percentStepped() {
        options.percent = percentStepper.doubleValue
        options.modeRaw = PrintScaleOptions.Mode.percent.rawValue
        refresh()
    }

    // MARK: NSPrintPanelAccessorizing

    nonisolated func localizedSummaryItems() -> [[NSPrintPanel.AccessorySummaryKey: String]] {
        MainActor.assumeIsolated {
            let value: String
            switch options.mode {
            case .percent: value = "%\(Int(options.percent.rounded()))"
            case .fitWhole: value = String(localized: "Tüm Görüntüyü Yazdır")
            case .fillPaper: value = String(localized: "Tüm Kâğıdı Doldur")
            }
            return [[.itemName: String(localized: "Ölçek"), .itemDescription: value]]
        }
    }

    nonisolated func keyPathsForValuesAffectingPreview() -> Set<String> {
        // `options` is a let; the panel observes these paths on this controller.
        ["options.modeRaw", "options.percent", "options.autoRotate"]
    }
}
