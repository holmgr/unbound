import AppKit
import UnboundCore

extension NSColor {
    public convenience init(readerRGB rgb: Int) {
        self.init(
            srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1
        )
    }
}

@MainActor
public enum NativeTypesetter {
    public static func render(
        _ flow: ReadingFlow, style: ReaderStyle, colors: ReaderColors, permit: SessionPermit
    ) throws -> NSAttributedString {
        try permit.check()
        guard style.isValid else { throw ReadingError.invalidStyle }
        let size = CGFloat(style.pointSize)
        let ink = NSColor(readerRGB: colors.ink)
        let link = NSColor(readerRGB: colors.link)
        let body = typeface(style.face, size: size)
        let title = typeface(style.face, size: size * 1.82, weight: .semibold)
        let heading = typeface(style.face, size: size * 1.29, weight: .semibold)
        let code = NSFont.monospacedSystemFont(ofSize: size * 0.88, weight: .regular)
        let caption = NSFont.systemFont(ofSize: max(13, size * 0.82), weight: .medium)
        let text = NSMutableAttributedString(
            string: flow.text, attributes: [.font: body, .foregroundColor: ink])
        text.beginEditing()
        defer { text.endEditing() }
        for item in flow.items {
            try permit.check()
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacing = size * 0.75
            paragraph.minimumLineHeight = size * style.lineHeight
            paragraph.lineBreakMode = .byWordWrapping
            var attributes: [NSAttributedString.Key: Any] = [:]
            let font: NSFont
            switch item.block?.kind {
            case .title, .heading:
                let large = item.block?.kind == .title
                font = large ? title : heading
                paragraph.headerLevel = large ? 1 : 2
                paragraph.paragraphSpacingBefore = item.range.location == 0 ? 0 : size * (large ? 1.4 : 0.8)
                paragraph.paragraphSpacing = size * 0.5
                paragraph.minimumLineHeight = font.pointSize * 1.2
            case .code:
                font = code
                paragraph.lineBreakMode = .byCharWrapping
                paragraph.firstLineHeadIndent = size * 0.8
                paragraph.headIndent = size * 0.8
            case .listItem:
                font = body
                paragraph.headIndent = size * 1.2
                paragraph.paragraphSpacing = size * 0.32
            case .body:
                font = body
            case nil:
                font = caption
                attributes[.foregroundColor] = link
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                // An in-process page index is the only permitted action, even for text resembling a URL.
                attributes[.link] = NSNumber(value: item.page)
            }
            attributes[.paragraphStyle] = paragraph
            attributes[.font] = font
            text.addAttributes(attributes, range: item.range)
            guard let block = item.block, block.kind != .title, block.kind != .heading else { continue }
            for fragment in block.fragments {
                for run in fragment.styles where run.isBold || run.isItalic || run.isCode {
                    let overlap = NSIntersectionRange(run.range, fragment.sourceRange)
                    guard overlap.length > 0 else { continue }
                    let offset =
                        item.range.location + fragment.readerRange.location
                        + overlap.location - fragment.sourceRange.location
                    let range = NSRange(location: offset, length: overlap.length)
                    var face = run.isCode ? code : font
                    if run.isBold { face = NSFontManager.shared.convert(face, toHaveTrait: .boldFontMask) }
                    if run.isItalic {
                        face = NSFontManager.shared.convert(face, toHaveTrait: .italicFontMask)
                    }
                    text.addAttribute(.font, value: face, range: range)
                }
            }
        }
        try permit.check()
        return text
    }

    private static func typeface(
        _ face: ReaderStyle.Face, size: CGFloat, weight: NSFont.Weight = .regular
    ) -> NSFont {
        let system = NSFont.systemFont(ofSize: size, weight: weight)
        guard face == .serif, let serif = system.fontDescriptor.withDesign(.serif) else { return system }
        return NSFont(descriptor: serif, size: size) ?? system
    }
}
