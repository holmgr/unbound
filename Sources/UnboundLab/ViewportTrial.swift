import AppKit
import UnboundCore
import UnboundFixtures
import UnboundRendering

extension Experiment {
    static func viewport() async throws {
        let data = await Task.detached { ScaleManual.text() }.value
        for scheme in [Scheme.light, .dark] {
            let host = window()
            let owner = WindowSession(scope: .ordinary)
            defer {
                owner.close()
                host.close()
            }
            host.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
            let reading = try await owner.open(OpenPDF(data: data))
            guard reading.summary.pageCount == 300 else { throw TrialError.setup }
            let reader = NativeReader(frame: bounds, owner: owner)
            host.contentView = reader
            for page in stride(from: 7, to: 300, by: 15) {
                let initial = try await owner.showPage(page)
                var baseline: (position: SourcePosition, y: CGFloat)?
                var shifts = [Int]()
                try await owner.progressiveReading(for: reading.revision) { frame in
                    let radius = baseline == nil ? 0 : (shifts.isEmpty ? 1 : 3)
                    guard frame.pages == (page - radius)..<(page + radius + 1),
                        try owner.perform(.read).anchor == initial.anchor
                    else { throw TrialError.setup }
                    let flow = try owner.read(frame)
                    try reader.display(frame, scheme: scheme, increasedContrast: false)
                    // Start inside the page. Only the renderer may restore the line on expansion.
                    if baseline == nil {
                        let prefix = "Record \(page * 7 + 3)."
                        guard
                            let passage = flow.items.first(where: { $0.block?.text.hasPrefix(prefix) == true }
                            )?.block
                        else { throw TrialError.setup }
                        try reader.reveal(passage.id, distanceFromTop: 16)
                    }
                    try autoreleasepool { try checkInk(draw(reader), scheme: scheme) }
                    guard reader.isUsingTextKit2, let position = reader.visiblePosition,
                        position.page == page, let index = flow.offset(for: position),
                        let text = reader.documentView as? NSTextView, text.visibleRect.minY > 0
                    else { throw TrialError.native }
                    let rect = text.firstRect(
                        forCharacterRange: NSRange(location: index, length: 1), actualRange: nil)
                    let local = text.convert(host.convertFromScreen(rect), from: nil)
                    guard !local.isEmpty, local.intersects(text.visibleRect) else { throw TrialError.scroll }
                    let y = local.minY - text.visibleRect.minY
                    if let baseline {
                        guard position == baseline.position else { throw TrialError.scroll }
                        shifts.append(Int(abs(y - baseline.y) * 1000))
                    } else {
                        baseline = (position, y)
                    }
                }
                guard shifts.count == 2 else { throw TrialError.setup }
                print("LAB:viewport:\(scheme.rawValue):\(page):\(shifts[0]):\(shifts[1])")
            }
        }
        print("LAB:expanded")
    }
}
