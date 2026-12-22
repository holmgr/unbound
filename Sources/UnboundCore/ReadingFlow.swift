import Foundation

public struct ReadingFlow: Sendable {
    public struct Item: Sendable {
        public let page: Int
        public let range: NSRange
        public let block: ReadingBlock?
        public let warning: PageWarning?
    }

    public let text: String
    public let items: [Item]
    let sourcePages: [ReadingPage]

    public init(pages: [ReadingPage]) {
        sourcePages = pages
        var value = ""
        var result: [Item] = []
        func append(page: Int, string: String, block: ReadingBlock? = nil, warning: PageWarning? = nil) {
            if !result.isEmpty { value += "\n" }
            let range = NSRange(location: value.utf16.count, length: string.utf16.count)
            result.append(Item(page: page, range: range, block: block, warning: warning))
            value += string
        }
        for page in pages {
            if let warning = page.warning {
                append(page: page.index, string: warning.prompt(for: page.index), warning: warning)
            }
            for block in page.blocks {
                append(page: page.index, string: block.text, block: block)
            }
        }
        text = value
        items = result
    }

    /// The intervening paragraph break belongs to the preceding block.
    public func position(at index: Int) -> SourcePosition? {
        guard index >= 0, index <= text.utf16.count,
            let item = items.last(where: { $0.range.location <= index })
        else { return nil }
        return item.block?.position(atUTF16: index - item.range.location)
            ?? SourcePosition(page: item.page, offset: 0)
    }

    public func offset(for position: SourcePosition) -> Int? {
        for item in items where item.page == position.page {
            if let offset = item.block?.offset(of: position) {
                return item.range.location + offset
            }
        }
        // Zero also denotes a page-only destination when no source text starts there.
        if position.offset == 0 { return items.first(where: { $0.page == position.page })?.range.location }
        return nil
    }
}

extension PageWarning {
    public func prompt(for index: Int) -> String {
        switch self {
        case .graphics:
            String(localized: "View graphics on page \(index + 1) in Original")
        case .complexLayout:
            String(localized: "Check the layout of page \(index + 1) in Original")
        case .restricted:
            String(localized: "Text access is restricted. View page \(index + 1) in Original")
        case .tooDense:
            String(localized: "View the full content of page \(index + 1) in Original")
        case .noText:
            String(localized: "No selectable text. View page \(index + 1) in Original")
        }
    }
}
