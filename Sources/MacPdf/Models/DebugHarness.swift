#if DEBUG
import AppKit
import PDFKit
import SwiftUI

/// Development aid: `MACPDF_SCRIPT="split;wait;shot:dual"` runs steps one second apart and draws the
/// app's own windows into PNG files in `MACPDF_SHOTS` (no screen recording permission needed).
@MainActor
enum DebugHarness {
    private static var settingsWindows: [NSWindow] = []
    /// The main view can appear more than once (e.g. when files open after launch); run once.
    private static var hasRun = false

    static func runIfRequested(openWindow: OpenWindowAction) {
        let env = ProcessInfo.processInfo.environment
        guard let script = env["MACPDF_SCRIPT"], !hasRun else { return }
        hasRun = true
        let dir = URL(fileURLWithPath: env["MACPDF_SHOTS"] ?? NSTemporaryDirectory())
        let steps = script.split(separator: ";").map { String($0).trimmingCharacters(in: .whitespaces) }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            for step in steps {
                if step.hasPrefix("pause:"), let secs = Double(step.dropFirst(6)) {
                    try? await Task.sleep(for: .seconds(secs))
                    continue
                }
                run(step, dir: dir, openWindow: openWindow)
                try? await Task.sleep(for: .seconds(1.2))
            }
            if env["MACPDF_QUIT"] != nil {
                // Test edits are never saved: quit without the save question.
                if AppState.shared.tabs.contains(where: \.hasUnsavedChanges) { AppState.shared.saveSession(); exit(0) }
                NSApp.terminate(nil)
            }
        }
    }

    private static func run(_ step: String, dir: URL, openWindow: OpenWindowAction) {
        let state = AppState.shared
        let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
        let arg = parts.count > 1 ? parts[1] : ""
        print("[harness]", step)
        switch parts[0] {
        case "split": state.toggleSplit()
        case "pane": state.activate(arg == "left" ? .left : .right)
        case "tab": if let i = Int(arg) { state.selectTabAtIndex(i) }
        case "closetab": state.closeCurrentTab()
        case "sidebar": state.selectedTab?.showSidebar(arg == "bookmarks" ? .bookmarks : .pages)
        case "hidesidebar": state.selectedTab?.toggleSidebar()
        case "reading": state.setReadingMode(ReadingMode(rawValue: arg) ?? .normal)
        case "page": if let i = Int(arg) { state.selectedTab?.goToPage(i - 1) }
        case "back": state.selectedTab?.goBack()
        case "rotate": state.selectedTab?.rotateCurrentPage(by: Int(arg) ?? 90)
        case "rotanims":   // rotate, then list the layers that got an animation
            state.selectedTab?.rotateCurrentPage(by: Int(arg) ?? 90)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                func walk(_ l: CALayer, _ d: Int) {
                    if let keys = l.animationKeys(), !keys.isEmpty {
                        print("[harness] anim", d, type(of: l), keys, l.bounds.size)
                    }
                    l.sublayers?.forEach { walk($0, d + 1) }
                }
                if let root = state.selectedTab?.pdfView.layer { walk(root, 0) }
                print("[harness] anims done")
            }
        case "tool": state.selectedTab?.activeTool = AnnotationTool.allCases.first { $0.rawValue == arg } ?? .pan
        case "about": openWindow(id: "about")
        case "scale": if let v = Double(arg) { state.selectedTab?.activeView.zoomToScale(v) }
        case "cmd":   // toolbar/menu commands on the selected tab
            guard let t = state.selectedTab else { break }
            switch arg {
            case "zoomin": t.zoomIn()
            case "zoomout": t.zoomOut()
            case "actual": t.zoomActualSize()
            case "fitwidth": t.fitWidth()
            case "next": t.nextPage()
            case "prev": t.previousPage()
            case "page3": t.goToPage(2)
            case "back": t.goBack()
            default: break
            }
        case "printto":   // printto:mode,percent,autoRotate,file — prints to a PDF file without the panel
            let f = arg.split(separator: ",").map(String.init)
            guard f.count == 4, let t = state.selectedTab else { break }
            let options = PrintScaleOptions()
            options.modeRaw = Int(f[0]) ?? 1
            options.percent = Double(f[1]) ?? 100
            options.autoRotate = f[2] == "1"
            let info = NSPrintInfo()
            info.paperSize = NSSize(width: 595, height: 842)   // A4
            info.orientation = .portrait
            for m in [\NSPrintInfo.topMargin, \.bottomMargin, \.leftMargin, \.rightMargin] { info[keyPath: m] = 0 }
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = URL(fileURLWithPath: f[3])
            let op = NSPrintOperation(view: PDFPrintView(document: t.document, options: options), printInfo: info)
            op.showsPrintPanel = false
            op.showsProgressPanel = false
            print("[harness] printed", op.run(), f[3])
            let acc = PrintScaleAccessory(options: options)
            _ = acc.view
            for k in acc.keyPathsForValuesAffectingPreview() { print("[harness] kvo", k, acc.value(forKeyPath: k) ?? "nil") }
            print("[harness] summary", acc.localizedSummaryItems())
        case "textarea":   // share of a page where a Select-tool drag selects instead of panning
            guard let t = state.selectedTab, let page = t.document.page(at: (Int(arg) ?? 1) - 1) else { break }
            let b = page.bounds(for: .cropBox)
            var chars = 0, area = 0, total = 0
            for y in stride(from: b.minY, to: b.maxY, by: 6) {
                for x in stride(from: b.minX, to: b.maxX, by: 6) {
                    let p = NSPoint(x: x, y: y)
                    total += 1
                    if page.characterIndex(at: p) != NSNotFound { chars += 1 }
                    if InteractivePDFView.isInTextArea(p, on: page) { area += 1 }
                }
            }
            print("[harness] textarea page", arg, "on-char", chars * 100 / max(total, 1), "% selects", area * 100 / max(total, 1), "%")
        case "drag":   // drag:x1,y1,x2,y2 in page points on the current page; prints the selection
            let f = arg.split(separator: ",").compactMap { Double($0) }
            guard f.count == 4, let t = state.selectedTab, let win = t.activeView.window else { break }
            let v = t.activeView
            guard let page = v.currentPage else { break }
            func winPoint(_ x: Double, _ y: Double) -> NSPoint {
                v.convert(v.convert(NSPoint(x: x, y: y), from: page), to: nil)
            }
            v.clearSelection()
            let a = winPoint(f[0], f[1]), b = winPoint(f[2], f[3])
            func ev(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            NSApp.postEvent(ev(.leftMouseDown, a), atStart: false)
            for i in 1...10 {
                let k = Double(i) / 10
                NSApp.postEvent(ev(.leftMouseDragged, NSPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)), atStart: false)
            }
            NSApp.postEvent(ev(.leftMouseUp, b), atStart: false)
        case "hover":   // hover:x,y in page points; then "cursor" prints which cursor is shown
            let f = arg.split(separator: ",").compactMap { Double($0) }
            guard f.count == 2, let t = state.selectedTab, let win = t.activeView.window,
                  let page = t.activeView.currentPage else { break }
            let v = t.activeView
            let p = v.convert(v.convert(NSPoint(x: f[0], y: f[1]), from: page), to: nil)
            v.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber,
                context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
            let c = NSCursor.current
            print("[harness] cursor", c == .iBeam ? "iBeam" : c == .openHand ? "openHand" : c == .arrow ? "arrow" : "other",
                  "tool", t.activeTool.rawValue)
        case "clicksel":   // clicksel:x,y in page points on the current page: word and line there
            let f = arg.split(separator: ",").compactMap { Double($0) }
            guard f.count == 2, let page = state.selectedTab?.activeView.currentPage else { break }
            let pt = NSPoint(x: f[0], y: f[1])
            let idx = InteractivePDFView.nearestCharacterIndex(to: pt, on: page) ?? -1
            let r = idx >= 0 ? page.selection(for: NSRange(location: idx, length: 1))?.bounds(for: page) ?? .zero : .zero
            print("[harness] clicksel", pt, "idx", idx, r, "word:",
                  (InteractivePDFView.clickSelection(at: pt, on: page, line: false)?.string ?? "nil").debugDescription,
                  "line:", (InteractivePDFView.clickSelection(at: pt, on: page, line: true)?.string ?? "nil").debugDescription,
                  "pageIndex", state.selectedTab?.document.index(for: page) ?? -1)
        case "dblclick":   // dblclick:x,y in page points: posts a real double click there
            let f = arg.split(separator: ",").compactMap { Double($0) }
            guard f.count == 2, let t = state.selectedTab, let win = t.activeView.window,
                  let page = t.activeView.currentPage else { break }
            let v = t.activeView
            let p = v.convert(v.convert(NSPoint(x: f[0], y: f[1]), from: page), to: nil)
            for (type, n) in [(NSEvent.EventType.leftMouseDown, 1), (.leftMouseUp, 1), (.leftMouseDown, 2), (.leftMouseUp, 2)] {
                NSApp.postEvent(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: 1)!, atStart: false)
            }
        case "charstate":   // how many characters of the current page have no place (infinite box)
            guard let page = state.selectedTab?.activeView.currentPage else { break }
            var bad = 0
            for i in 0..<page.numberOfCharacters {
                let r = page.selection(for: NSRange(location: i, length: 1))?.bounds(for: page) ?? .null
                if r.isNull || r.isInfinite || !r.origin.x.isFinite { bad += 1 }
            }
            print("[harness] charstate bad", bad, "of", page.numberOfCharacters, "arg", arg)
        case "selection":
            let text = state.selectedTab?.activeView.currentSelection?.string ?? ""
            print("[harness] selection", text.count, "chars:", text.prefix(120).replacingOccurrences(of: "\n", with: " | "))
        case "views":   // zoom and page of every view, and what the toolbar shows
            for t in state.tabs {
                func desc(_ v: InteractivePDFView?) -> String {
                    guard let v else { return "-" }
                    let idx = v.currentPage.map { t.document.index(for: $0) } ?? -1
                    return String(format: "scale=%.3f page=%d inWindow=%@", v.scaleFactor, idx + 1, v.window != nil ? "y" : "n")
                }
                print("[harness] views", t.document.documentURL?.lastPathComponent ?? "?", "primary:", desc(t.pdfView),
                      "| secondary:", desc(t.secondaryView), "| toolbar: scale", String(format: "%.3f", t.scaleFactor),
                      "page", t.currentPageIndex + 1, "| active:", t.activeView === t.pdfView ? "primary" : "secondary")
            }
        case "wid":
            if let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" || $0.title.contains("MacPdf") }) {
                print("[harness] pages wid", w.windowNumber)
            }
        case "layershot":   // the PDF view's layer tree, including PDFKit's page tiles
            if let view = state.selectedTab?.pdfView, let layer = view.layer {
                let scale = view.window?.backingScaleFactor ?? 2
                let w = Int(view.bounds.width * scale), h = Int(view.bounds.height * scale)
                if let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    ctx.scaleBy(x: scale, y: scale)
                    if view.isFlipped { ctx.translateBy(x: 0, y: view.bounds.height); ctx.scaleBy(x: 1, y: -1) }
                    layer.render(in: ctx)
                    if let img = ctx.makeImage() {
                        let url = dir.appendingPathComponent("\(arg).png")
                        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: url)
                        print("[harness] wrote", url.path, "layer")
                    }
                }
            }
        case "pagepng":   // pagepng:name — page 1 drawn by PDFKit at 4×, annotations included
            if let page = state.selectedTab?.document.page(at: 0) {
                let size = page.bounds(for: .cropBox).size
                let img = page.thumbnail(of: NSSize(width: size.width * 4, height: size.height * 4), for: .cropBox)
                let url = dir.appendingPathComponent("\(arg).png")
                if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                    try? rep.representation(using: .png, properties: [:])?.write(to: url)
                    print("[harness] wrote", url.path, "page")
                }
            }
        case "zoomrect":   // zoomrect:x,y,w,h in view points
            if let v = state.selectedTab?.pdfView {
                let n = arg.split(separator: ",").compactMap { Double($0) }
                if n.count == 4 {
                    let r = NSRect(x: n[0], y: n[1], width: n[2], height: n[3])
                    let mid = NSPoint(x: r.midX, y: r.midY)
                    let before = v.page(for: mid, nearest: true).map { v.convert(mid, to: $0) } ?? .zero
                    v.zoom(into: r, clickedAt: mid, zoomOut: false)
                    let c = NSPoint(x: v.bounds.midX, y: v.bounds.midY)
                    let after = v.page(for: c, nearest: true).map { v.convert(c, to: $0) } ?? .zero
                    print("[harness] pages zoomrect scale", v.scaleFactor, "target", before, "now centered", after)
                }
            }
        case "drag":   // drag:x1,y1,x2,y2 in page points of the current page, as left-button events
            if let view = state.selectedTab?.pdfView, let win = view.window, let page = view.currentPage {
                let n = arg.split(separator: ",").compactMap { Double($0) }
                if n.count == 4 {
                    func wp(_ x: Double, _ y: Double) -> NSPoint { view.convert(view.convert(NSPoint(x: x, y: y), from: page), to: nil) }
                    let a = wp(n[0], n[1]), b = wp(n[2], n[3])
                    let mid = NSPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                    for (type, p) in [(NSEvent.EventType.leftMouseDown, a), (.leftMouseDragged, mid), (.leftMouseDragged, b), (.leftMouseUp, b)] {
                        if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                            NSApp.postEvent(e, atStart: false)
                        }
                    }
                }
            }
        case "savenote":
            if let tab = state.selectedTab, let session = tab.activeNoteSession {
                tab.saveNoteEdit(session: session, result: NoteEditResult(text: arg, noteColor: .yellow, textColor: .black, fontSize: 14))
            }
        case "undo2": state.selectedTab?.performUndo()
        case "notes":
            if let page = state.selectedTab?.pdfView.currentPage {
                print("[harness] pages notes", page.annotations.filter { AnnotationKind($0) == .note }.map { "\($0.bounds)" },
                      "dirty", state.selectedTab?.hasUnsavedChanges ?? false, "sheet", state.selectedTab?.activeNoteSession != nil)
            }
        case "tree":
            func walk(_ v: NSView, _ d: Int) {
                guard d < 5 else { return }
                let bg = (v as? NSClipView).map { "clip drawsBg=\($0.drawsBackground) bg=\($0.backgroundColor)" }
                    ?? (v as? NSScrollView).map { "scroll drawsBg=\($0.drawsBackground) bg=\($0.backgroundColor)" } ?? ""
                print("[harness] pages tree", String(repeating: "  ", count: d), type(of: v), v.frame, "filters=\(v.contentFilters.count)", bg,
                      "layerBg=\(v.layer?.backgroundColor.map { "\($0)" } ?? "-")")
                v.subviews.forEach { walk($0, d + 1) }
            }
            if let v = state.selectedTab?.pdfView { walk(v, 0) }
        case "right":   // right:dy — right-button press, drag by dy points (0: a plain click), release
            if let view = state.selectedTab?.pdfView, let win = view.window {
                let a = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
                let dy = Double(arg) ?? 0
                let b = NSPoint(x: a.x, y: a.y + dy)
                print("[harness] pages scroll before", view.documentView?.enclosingScrollView?.contentView.bounds.origin.y ?? 0)
                var token: NSObjectProtocol?
                token = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { note in
                    let menu = note.object as? NSMenu
                    print("[harness] pages menu opened with", menu?.items.count ?? 0, "items", menu.map { ObjectIdentifier($0).hashValue } ?? 0, menu?.items.first?.title ?? "")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { menu?.cancelTracking() }
                    if let token { NotificationCenter.default.removeObserver(token) }
                }
                var events: [(NSEvent.EventType, NSPoint)] = [(.rightMouseDown, a)]
                if dy != 0 { events += [(.rightMouseDragged, NSPoint(x: a.x, y: a.y + dy / 2)), (.rightMouseDragged, b)] }
                events.append((.rightMouseUp, b))
                for (type, p) in events {
                    if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                        NSApp.postEvent(e, atStart: false)
                    }
                }
            }
        case "layers":   // layer tree of the first page view
            func find(_ v: NSView) -> NSView? {
                if String(describing: type(of: v)) == "PDFPageView" { return v }
                for sub in v.subviews { if let f = find(sub) { return f } }
                return nil
            }
            func walk(_ l: CALayer, _ d: Int) {
                guard d < 7 else { return }
                print("[harness] pages layer", String(repeating: "  ", count: d), type(of: l), l.name ?? "", l.frame,
                      "scale=\(l.contentsScale)", "contents=\(l.contents.map { c -> String in CFGetTypeID(c as CFTypeRef) == CGImage.typeID ? "\((c as! CGImage).width)px" : "\(type(of: c))" } ?? "-")")
                l.sublayers?.forEach { walk($0, d + 1) }
            }
            if let v = state.selectedTab?.pdfView, let pv = find(v), let l = pv.layer { walk(l, 0) }
        case "effectpng":   // draws the first annotation-effect layer itself at its contentsScale
            func findLayer(_ l: CALayer) -> CALayer? {
                if String(describing: type(of: l)) == "PDFPageLayerAnnotationEffect" { return l }
                for sub in l.sublayers ?? [] { if let f = findLayer(sub) { return f } }
                return nil
            }
            if let root = state.selectedTab?.pdfView.documentView?.layer, let l = findLayer(root) {
                let sc = l.contentsScale
                let w = Int(l.bounds.width * sc), h = Int(l.bounds.height * sc)
                if let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                    ctx.scaleBy(x: sc, y: sc)
                    l.draw(in: ctx)
                    if let img = ctx.makeImage() {
                        let url = dir.appendingPathComponent("\(arg).png")
                        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: url)
                        print("[harness] wrote", url.path, "effect", w, h, "delegate", String(describing: l.delegate.map { type(of: $0) }))
                    }
                }
            }
        case "iconscale": if let v = Double(arg) { AppSettings.shared.toolbarIconScale = v }
        case "edit": AppSettings.shared.isToolbarEditMode = arg != "off"
        case "hide": if let item = ToolbarItemID(rawValue: arg) { AppSettings.shared.toggleToolbarItem(item) }
        case "resettoolbar": AppSettings.shared.resetToolbar()
        case "settings":
            // Drawn in a window of its own: the Settings scene cannot be opened from code.
            setenv("MACPDF_SETTINGS_TAB", arg.isEmpty ? "general" : arg, 1)
            let host = NSHostingView(rootView: SettingsView(settings: AppSettings.shared, appState: state))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.title = "Settings \(arg)"
            window.contentView = host
            window.setContentSize(host.fittingSize)
            window.orderFront(nil)
            settingsWindows.append(window)
        case "closesettings": settingsWindows.forEach { $0.close() }; settingsWindows.removeAll()
        case "export": state.exportPagesOfCurrentTab()
        case "exportto":   // exportto:3-5|/path/out.pdf
            let bits = arg.split(separator: "|").map(String.init)
            if let tab = state.selectedTab, bits.count == 2,
               case .success(let pages) = PageRange.parse(bits[0], pageCount: tab.pageCount) {
                print("[harness] export ok:", tab.exportPages(pages, to: URL(fileURLWithPath: bits[1])))
            }
        case "append": state.selectedTab?.appendDocument(from: URL(fileURLWithPath: arg))
        case "undo": state.selectedTab?.performUndo()
        case "redo": state.selectedTab?.performRedo()
        case "save": print("[harness] save", state.selectedTab?.save() ?? false)
        case "pick", "pickrect":   // page points; pick:x,y[,+] and pickrect:x1,y1,x2,y2
            guard let v = state.selectedTab?.activeView, let page = v.currentPage else { break }
            let n = arg.split(separator: ",").compactMap { Double($0) }
            if parts[0] == "pick" {
                v.objectSelection.pick(at: v.convert(NSPoint(x: n[0], y: n[1]), from: page), extend: arg.hasSuffix("+"))
            } else {
                v.objectSelection.pick(in: v.convert(NSRect(x: n[0], y: n[1], width: n[2] - n[0], height: n[3] - n[1]), from: page), extend: false)
            }
            print("[harness] picked", v.objectSelection.debugDescription)
        case "key":   // key:51 is ⌫, key:53 is Esc
            if let win = state.selectedTab?.activeView.window, let code = UInt16(arg),
               let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: win.windowNumber, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}",
                                        isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) }
        case "info":   // info: shows it; info:Title sets the title; info:- removes everything
            guard let t = state.selectedTab else { break }
            if arg == "sheet" { state.showInfoOfCurrentTab() } else if arg == "-" { t.setDocumentInfo(DocumentInfo(), removingEverything: true) } else if !arg.isEmpty {
                var i = t.documentInfo; i.title = arg; t.setDocumentInfo(i, removingEverything: false)
            }
            print("[harness] info", t.documentInfo.attributes.map { "\($0.key)=\($0.value)" }.sorted(), "xmp", t.xmpText?.count ?? 0)
        case "repeated": state.selectedTab?.deleteRepeatedContent()
            print("[harness] repeated", state.selectedTab?.repeatedRequest?.varies ?? "yok", state.selectedTab?.activeView.objectSelection.debugDescription ?? "")
        case "closesheet":
            state.infoTabID = nil; state.selectedTab?.repeatedRequest = nil
        case "deleterepeated":   // without the sheet: scans, deletes, prints how long it took
            guard let t = state.selectedTab, let r = t.repeatedRequest else { break }
            let byPlace = arg == "place"
            t.repeatedRequest = nil
            let finder = RepeatedContent(document: t.document, picked: r.picked)
            Task { @MainActor in
                var began = Date()
                func lap() -> Int { defer { began = Date() }; return Int(-began.timeIntervalSinceNow * 1000) }
                finder.scan(); print("[harness] repeat started", lap(), "ms")
                while finder.phase == .scanning { try? await Task.sleep(for: .milliseconds(20)) }
                let all = Array(0..<t.pageCount)
                print("[harness] repeat scanned", lap(), "ms same", finder.affected(all, byPlace: false).count, "place", finder.affected(all, byPlace: true).count)
                let changes = await finder.edited(all, byPlace: byPlace) ?? []
                print("[harness] repeat edited", lap(), "ms", changes.count)
                t.applyRepeatedDeletion(changes)
                print("[harness] repeat applied", lap(), "ms")
            }
        case "delete":
            let began = Date()
            state.selectedTab?.deleteSelection()
            print("[harness] deleted in", Int(-began.timeIntervalSinceNow * 1000), "ms")
        case "pagetext":
            guard let t = state.selectedTab, let page = t.activeView.currentPage else { break }
            print("[harness] pagetext", t.currentPageIndex + 1, "of", t.document.pageCount, "chars", page.numberOfCharacters, "annots", page.annotations.count,
                  "dirty", t.hasUnsavedChanges, "undo", t.canUndo, "redo", t.canRedo,
                  "scroll", t.activeView.documentView?.enclosingScrollView?.contentView.bounds.origin ?? .zero, (page.string ?? "").prefix(160).debugDescription)
        case "textbox":   // textbox:x,y on the current page, in page points
            if let tab = state.selectedTab, let page = tab.pdfView.currentPage {
                let xy = arg.split(separator: ",").compactMap { Double($0) }
                tab.pdfView.createTextBox(at: NSPoint(x: xy.first ?? 100, y: xy.last ?? 600), on: page)
            }
        case "note":
            if let tab = state.selectedTab, let page = tab.pdfView.currentPage {
                let xy = arg.split(separator: ",").compactMap { Double($0) }
                tab.pdfView.createNote(at: NSPoint(x: xy.first ?? 300, y: xy.last ?? 500), on: page)
            }
        case "middlepan":   // middlepan:dy — a wheel-button drag of dy points, through the event queue
            if let view = state.selectedTab?.pdfView, let win = view.window {
                let start = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
                let dy = Double(arg) ?? 200
                print("[harness] pages scroll before", view.documentView?.enclosingScrollView?.contentView.bounds.origin.y ?? 0)
                for (type, y) in [(CGEventType.otherMouseDown, 0.0), (.otherMouseDragged, dy / 2), (.otherMouseDragged, dy), (.otherMouseUp, dy)] {
                    let p = NSPoint(x: start.x, y: start.y + y)
                    let screen = win.convertPoint(toScreen: p)
                    let flipped = CGPoint(x: screen.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - screen.y)
                    guard let cg = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: flipped, mouseButton: .center),
                          let ev = NSEvent(cgEvent: cg),
                          let local = NSEvent.mouseEvent(with: ev.type, location: p, modifierFlags: [], timestamp: ev.timestamp,
                                                         windowNumber: win.windowNumber, context: nil, eventNumber: 0,
                                                         clickCount: 1, pressure: 1) else { continue }
                    _ = local
                    // Rebuild with the button number, aimed at this window.
                    if let c2 = local.cgEvent {
                        c2.setIntegerValueField(.mouseEventButtonNumber, value: 2)
                        if let final = NSEvent(cgEvent: c2) { NSApp.postEvent(final, atStart: false) }
                    }
                }
            }
        case "scrollpos":
            print("[harness] pages scroll now", state.selectedTab?.pdfView.documentView?.enclosingScrollView?.contentView.bounds.origin.y ?? 0)
        case "type": state.selectedTab?.pdfView.textBoxEditor?.debugType(arg)
        case "size": state.selectedTab?.pdfView.textBoxEditor?.debugSetSize(CGFloat(Double(arg) ?? 14))
        case "finish": state.selectedTab?.pdfView.finishTextBoxEditing()
        case "boxes":
            if let tab = state.selectedTab, let page = tab.pdfView.currentPage {
                let boxes = page.annotations.filter { AnnotationKind($0) == .textBox }
                print("[harness] pages textboxes:", boxes.map { "\($0.contents ?? "") \(Int($0.font?.pointSize ?? 0))pt \($0.bounds)" },
                      "dirty", tab.hasUnsavedChanges, "editing", tab.pdfView.textBoxEditor != nil)
            }
        case "saveas": // writes a copy through the normal save path
            if let tab = state.selectedTab { print("[harness] pages now", tab.pageCount, "dirty", tab.hasUnsavedChanges) }
        case "state":
            print("[harness] tabs=\(state.tabs.map(\.title)) split=\(state.isSplit) left=\(state.leftTab?.title ?? "-") right=\(state.rightTab?.title ?? "-") active=\(state.activePane) page=\(state.selectedTab.map { $0.currentPageIndex + 1 } ?? 0) back=\(state.selectedTab?.canGoBack ?? false) attached=\(state.leftTab?.pdfView.window != nil)")
        case "shot": shoot(name: arg.isEmpty ? "shot" : arg, dir: dir)
        default: print("[harness] unknown step", step)
        }
    }

    private static func shoot(name: String, dir: URL) {
        for (i, window) in NSApp.windows.enumerated() where window.isVisible {
            guard let view = window.contentView?.superview ?? window.contentView else { continue }
            let bounds = view.bounds
            guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { continue }
            view.cacheDisplay(in: bounds, to: rep)
            let url = dir.appendingPathComponent("\(name)-\(i).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            print("[harness] wrote", url.path, window.title)
        }
    }
}
#endif
