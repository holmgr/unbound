import CoreGraphics
import Foundation

/// PDFKit owns Unicode text, line boundaries and source coordinates. Collect only paint and
/// font information here. Asking for an attributed selection leaks page text on macOS 27.3.
struct PagePaint {
    private struct Font: Equatable {
        var bold = false
        var italic = false
        var code = false
        var size: CGFloat = 0
        var byteWidth = 1

        init(_ dictionary: CGPDFDictionaryRef, size: CGFloat) {
            self.size = size
            var name: UnsafePointer<CChar>?
            if CGPDFDictionaryGetName(dictionary, "BaseFont", &name), let name {
                let family = String(cString: name).lowercased()
                bold = ["bold", "black", "demi", "heavy"].contains { family.contains($0) }
                italic = family.contains("italic") || family.contains("oblique")
                code = ["mono", "courier", "menlo", "consolas", "typewriter"].contains { family.contains($0) }
            }
            if CGPDFDictionaryGetName(dictionary, "Subtype", &name), let name,
                String(cString: name) == "Type0"
            {
                byteWidth = 2
            }
            var descriptor: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(dictionary, "FontDescriptor", &descriptor), let descriptor {
                var flags: CGPDFInteger = 0
                var weight: CGPDFReal = 0
                _ = CGPDFDictionaryGetInteger(descriptor, "Flags", &flags)
                _ = CGPDFDictionaryGetNumber(descriptor, "FontWeight", &weight)
                italic = italic || flags & 64 != 0
                code = code || flags & 1 != 0
                bold = bold || weight >= 600 || flags & (1 << 18) != 0
            }
        }

        func style(_ range: NSRange) -> SourceStyle {
            SourceStyle(range: range, size: size, isBold: bold, isItalic: italic, isCode: code)
        }
    }

    private struct State {
        var transform = CGAffineTransform.identity
        var leading: CGFloat = 0
        var rise: CGFloat = 0
        var invisible = false
        var font: Font?
    }

    private struct Run {
        let font: Font
        let x: CGFloat
        var glyphs: Int
    }

    private var state = State()
    private var stack: [State] = []
    private var line = CGAffineTransform.identity
    private var rows: [Int: [Run]] = [:]
    private var remainingBytes = 640_000
    private var runCount = 0
    private(set) var warning: PageWarning?

    static func scan(_ ref: CGPDFPage) -> Self {
        var paint = Self()
        guard let table = CGPDFOperatorTableCreate() else {
            paint.warning = .complexLayout
            return paint
        }
        defer { CGPDFOperatorTableRelease(table) }
        registerOperators(table)
        let stream = CGPDFContentStreamCreateWithPage(ref)
        defer { CGPDFContentStreamRelease(stream) }
        let completed = withUnsafeMutablePointer(to: &paint) { value in
            let scanner = CGPDFScannerCreate(stream, table, value)
            defer { CGPDFScannerRelease(scanner) }
            return CGPDFScannerScan(scanner)
        }
        if !completed { paint.warning = .complexLayout }
        return paint
    }

    /// PDF operators need not be emitted in reading order. Match their baselines to the
    /// selection bounds, then align inline changes only when glyph counts agree with the text.
    func styles(for text: String, range: NSRange, box: CGRect) -> [SourceStyle]? {
        let baseline = box.minY + box.height * 0.21
        guard baseline.isFinite, abs(baseline) < 1_000_000 else { return nil }
        let center = Int(baseline.rounded())
        let tolerance = Int(min(40, max(2, box.height * 0.42)))
        var candidates: [Run]?
        for delta in 0...tolerance {
            if let row = rows[center - delta] ?? rows[center + delta] {
                candidates = row
                break
            }
        }
        guard let candidates, let first = candidates.first else { return nil }
        // PDFKit can flatten an entire row of cells or a raised exponent into a
        // single string. A second baseline within its ink or exceptionally wide
        // spacing makes the resulting character order unreliable.
        if box.width > CGFloat(range.length) * first.font.size * 1.35 || text.contains("\t") {
            return nil
        }
        let radius = Int(min(96, ceil(box.height)))
        for row in (center - radius)...(center + radius) {
            guard CGFloat(row) > box.minY, CGFloat(row) < box.maxY,
                abs(row - center) > max(2, Int(first.font.size * 0.16)),
                let other = rows[row]
            else { continue }
            if other.contains(where: { run in
                run.x >= box.minX - 2 && run.x <= box.maxX + 2
                    && min(first.font.size, run.font.size) < max(first.font.size, run.font.size) * 0.85
            }) {
                return nil
            }
        }
        if candidates.allSatisfy({ $0.font == first.font }) { return [first.font.style(range)] }
        let runs = candidates.sorted { $0.x < $1.x }
        var offsets: [Int] = []
        var offset = range.location
        for scalar in text.unicodeScalars {
            if !scalar.properties.isWhitespace { offsets.append(offset) }
            offset += scalar.utf16.count
        }
        guard !offsets.isEmpty, runs.reduce(0, { $0 + $1.glyphs }) == offsets.count else { return nil }
        var consumed = 0
        var start = range.location
        var styles: [SourceStyle] = []
        for run in runs where run.glyphs > 0 {
            consumed += run.glyphs
            let end = consumed == offsets.count ? NSMaxRange(range) : offsets[consumed]
            styles.append(run.font.style(NSRange(location: start, length: end - start)))
            start = end
        }
        return styles
    }

    private mutating func selectFont(_ scanner: CGPDFScannerRef) {
        var size: CGPDFReal = 0
        var name: UnsafePointer<CChar>?
        var dictionary: CGPDFDictionaryRef?
        state.font = nil
        guard CGPDFScannerPopNumber(scanner, &size), CGPDFScannerPopName(scanner, &name),
            let name,
            let resource = CGPDFContentStreamGetResource(
                CGPDFScannerGetContentStream(scanner), "Font", name),
            CGPDFObjectGetValue(resource, .dictionary, &dictionary), let dictionary
        else { return }
        state.font = Font(dictionary, size: abs(size))
    }

    private mutating func show(_ string: CGPDFStringRef, scanner: CGPDFScannerRef) {
        let transform = line.concatenating(state.transform)
        guard var font = state.font, abs(transform.tx) < 1_000_000, abs(transform.ty) < 1_000_000 else {
            warning = .complexLayout
            return
        }
        font.size *= hypot(transform.c, transform.d)
        guard font.size.isFinite, font.size > 0, font.size < 10_000 else {
            warning = .complexLayout
            return
        }
        let length = CGPDFStringGetLength(string)
        guard length <= remainingBytes, runCount < 80_000 else {
            warning = .tooDense
            CGPDFScannerStop(scanner)
            return
        }
        remainingBytes -= length
        guard length > 0, let data = CGPDFStringGetBytePtr(string) else { return }
        var glyphs = length / font.byteWidth
        if font.byteWidth == 1 {
            for i in 0..<length where [9, 10, 13, 32, 160].contains(data[i]) { glyphs -= 1 }
        }
        guard glyphs > 0 else { return }
        if warning == nil
            && (transform.a <= 0 || abs(transform.b) > abs(transform.a) * 0.08
                || state.rise != 0 || state.invisible)
        {
            warning = .complexLayout
        }
        runCount += 1
        let key = Int(transform.ty.rounded())
        if let last = rows[key]?.last, last.font == font {
            let index = rows[key, default: []].count - 1
            rows[key, default: []][index].glyphs += glyphs
        } else {
            guard rows[key, default: []].count < 2_048 else {
                warning = .tooDense
                CGPDFScannerStop(scanner)
                return
            }
            rows[key, default: []].append(Run(font: font, x: transform.tx, glyphs: glyphs))
        }
    }

    private mutating func drawArray(_ scanner: CGPDFScannerRef) {
        var array: CGPDFArrayRef?
        guard CGPDFScannerPopArray(scanner, &array), let array else { return }
        let count = CGPDFArrayGetCount(array)
        guard count <= 160_000 else {
            warning = .tooDense
            CGPDFScannerStop(scanner)
            return
        }
        for i in 0..<count {
            var value: CGPDFStringRef?
            if CGPDFArrayGetString(array, i, &value), let value {
                show(value, scanner: scanner)
                if warning == .tooDense { return }
            }
        }
    }
}

extension PagePaint {
    private static func context(_ pointer: UnsafeMutableRawPointer?) -> UnsafeMutablePointer<Self>? {
        pointer?.assumingMemoryBound(to: Self.self)
    }

    private static func readMatrix(_ scanner: CGPDFScannerRef) -> CGAffineTransform? {
        var m = CGAffineTransform.identity
        guard CGPDFScannerPopNumber(scanner, &m.ty), CGPDFScannerPopNumber(scanner, &m.tx),
            CGPDFScannerPopNumber(scanner, &m.d), CGPDFScannerPopNumber(scanner, &m.c),
            CGPDFScannerPopNumber(scanner, &m.b), CGPDFScannerPopNumber(scanner, &m.a)
        else { return nil }
        return m
    }

    private mutating func move(_ scanner: CGPDFScannerRef, settingLeading: Bool) {
        var x: CGFloat = 0
        var y: CGFloat = 0
        guard CGPDFScannerPopNumber(scanner, &y), CGPDFScannerPopNumber(scanner, &x) else { return }
        if settingLeading { state.leading = -y }
        line = line.translatedBy(x: x, y: y)
    }

    private static func registerOperators(_ table: CGPDFOperatorTableRef) {
        for name in ["Do", "BI", "EI", "sh", "S", "s", "f", "F", "f*", "B", "B*", "b", "b*"] {
            CGPDFOperatorTableSetCallback(table, name) { _, pointer in
                guard let p = PagePaint.context(pointer), p.pointee.warning == nil else { return }
                p.pointee.warning = .graphics
            }
        }
        CGPDFOperatorTableSetCallback(table, "q") { scanner, pointer in
            guard let p = PagePaint.context(pointer) else { return }
            if p.pointee.stack.count >= 128 {
                p.pointee.warning = .complexLayout
                CGPDFScannerStop(scanner)
                return
            }
            p.pointee.stack.append(p.pointee.state)
        }
        CGPDFOperatorTableSetCallback(table, "Q") { _, pointer in
            guard let p = PagePaint.context(pointer), let state = p.pointee.stack.popLast() else { return }
            p.pointee.state = state
        }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, pointer in
            guard let p = PagePaint.context(pointer), let matrix = PagePaint.readMatrix(scanner) else {
                return
            }
            p.pointee.state.transform = matrix.concatenating(p.pointee.state.transform)
        }
        CGPDFOperatorTableSetCallback(table, "BT") { _, p in PagePaint.context(p)?.pointee.line = .identity }
        CGPDFOperatorTableSetCallback(table, "Tm") { scanner, pointer in
            guard let matrix = PagePaint.readMatrix(scanner) else { return }
            PagePaint.context(pointer)?.pointee.line = matrix
        }
        CGPDFOperatorTableSetCallback(table, "Tf") { scanner, p in
            PagePaint.context(p)?.pointee.selectFont(scanner)
        }
        CGPDFOperatorTableSetCallback(table, "Ts") { scanner, p in
            var value: CGFloat = 0
            if CGPDFScannerPopNumber(scanner, &value) { PagePaint.context(p)?.pointee.state.rise = value }
        }
        CGPDFOperatorTableSetCallback(table, "Tr") { scanner, p in
            var value: CGPDFInteger = 0
            if CGPDFScannerPopInteger(scanner, &value) {
                PagePaint.context(p)?.pointee.state.invisible = value == 3 || value == 7
            }
        }
        CGPDFOperatorTableSetCallback(table, "TL") { scanner, p in
            var amount: CGFloat = 0
            if CGPDFScannerPopNumber(scanner, &amount) {
                PagePaint.context(p)?.pointee.state.leading = amount
            }
        }
        CGPDFOperatorTableSetCallback(table, "Td") { s, p in
            PagePaint.context(p)?.pointee.move(s, settingLeading: false)
        }
        CGPDFOperatorTableSetCallback(table, "TD") { s, p in
            PagePaint.context(p)?.pointee.move(s, settingLeading: true)
        }
        CGPDFOperatorTableSetCallback(table, "T*") { _, pointer in
            guard let p = PagePaint.context(pointer) else { return }
            p.pointee.line = p.pointee.line.translatedBy(x: 0, y: -p.pointee.state.leading)
        }
        for name in ["'", "\""] {
            CGPDFOperatorTableSetCallback(table, name) { scanner, pointer in
                guard let p = PagePaint.context(pointer) else { return }
                p.pointee.line = p.pointee.line.translatedBy(x: 0, y: -p.pointee.state.leading)
                var value: CGPDFStringRef?
                if CGPDFScannerPopString(scanner, &value), let value {
                    p.pointee.show(value, scanner: scanner)
                }
            }
        }
        CGPDFOperatorTableSetCallback(table, "Tj") { scanner, pointer in
            var value: CGPDFStringRef?
            if CGPDFScannerPopString(scanner, &value), let value {
                PagePaint.context(pointer)?.pointee.show(value, scanner: scanner)
            }
        }
        CGPDFOperatorTableSetCallback(table, "TJ") { s, p in PagePaint.context(p)?.pointee.drawArray(s) }
    }
}
