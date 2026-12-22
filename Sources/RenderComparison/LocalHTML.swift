import Foundation
import UnboundCore

/// Development-only WebKit candidate. Text occupies HTML text nodes only.
enum LocalHTML {
    static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    static func render(
        _ flow: ReadingFlow, style: ReaderStyle, colors: ReaderColors, permit: SessionPermit
    ) throws -> String {
        try permit.check()
        guard style.isValid else { throw ReadingError.invalidStyle }
        let family = style.face == .serif ? "ui-serif, Georgia, serif" : "-apple-system, sans-serif"
        let policy =
            "default-src 'none'; script-src 'none'; base-uri 'none'; form-action 'none'; style-src 'unsafe-inline'"
        func css(_ color: Int) -> String { String(format: "#%06X", color) }

        var html = """
            <!doctype html><html><head><meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="\(policy)">
            <style>
            html { background: \(css(colors.canvas)); color: \(css(colors.ink)); }
            body { max-width: \(style.measure)px; margin: auto; padding: 48px 28px 96px;
                   font: \(style.pointSize)px/\(style.lineHeight) \(family); overflow-wrap: anywhere; }
            h1, h2 { font-weight: 600; line-height: 1.2; margin: 1em 0 .45em; }
            h1 { font-size: 1.82em; } h2 { font-size: 1.29em; }
            body > :first-child { margin-top: 0; }
            p { margin: 0 0 .75em; }
            pre { font: .88em/1.5 ui-monospace, monospace; white-space: pre-wrap; padding-inline-start: .8em; }
            a { color: \(css(colors.link)); font: 500 .82em -apple-system, sans-serif; }
            </style></head><body>
            """
        let text = flow.text as NSString
        for item in flow.items {
            try permit.check()
            let string = text.substring(with: item.range)
            guard let block = item.block else {
                html += "<p><a href=\"#original-\(item.page)\">\(escape(string))</a></p>"
                continue
            }
            let tag: String
            switch block.kind {
            case .title: tag = "h1"
            case .heading: tag = "h2"
            case .code: tag = "pre"
            case .body, .listItem: tag = "p"
            }
            let fragment = "p\(block.id.page)-\(block.id.offset)"
            html += "<\(tag) id=\"\(fragment)\" dir=\"auto\">\(inline(block))</\(tag)>"
        }
        try permit.check()
        return html + "</body></html>"
    }

    private static func inline(_ block: ReadingBlock) -> String {
        let text = block.text as NSString
        var position = 0
        var output = ""
        for fragment in block.fragments {
            for style in fragment.styles where style.isBold || style.isItalic {
                let overlap = NSIntersectionRange(style.range, fragment.sourceRange)
                if overlap.length == 0 { continue }
                let start = fragment.readerRange.location + overlap.location - fragment.sourceRange.location
                output += escape(text.substring(with: NSRange(location: position, length: start - position)))
                let attributed = text.substring(with: NSRange(location: start, length: overlap.length))
                var run = escape(attributed)
                if style.isItalic { run = "<em>\(run)</em>" }
                if style.isBold { run = "<strong>\(run)</strong>" }
                output += run
                position = start + overlap.length
            }
        }
        return output + escape(text.substring(from: position))
    }
}
