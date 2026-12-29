import SwiftUI
import UnboundCore

/// Toolbar buttons and Go commands can fire before SwiftUI redraws. Resolve
/// the same bounds again when the action runs, including for a stale button.
@MainActor
struct PageNavigation {
    enum Direction: Int {
        case previous = -1
        case next = 1
    }
    let display: ReadingPresentation?
    let jump: (@MainActor (ReadingJump) -> Void)?

    func destination(_ direction: Direction) -> Int? {
        guard let index = display?.visiblePage, let count = display?.reading?.summary.pageCount else {
            return nil
        }
        let target = index + direction.rawValue
        return (0..<count).contains(target) ? target : nil
    }

    func turn(_ direction: Direction) {
        if let target = destination(direction) { jump?(.page(target)) }
    }
}

struct ReaderPageControls: View {
    let display: ReadingPresentation
    let jump: @MainActor (ReadingJump) -> Void

    var body: some View {
        if let index = display.visiblePage, let count = display.reading?.summary.pageCount {
            let pages = PageNavigation(display: display, jump: jump)
            HStack(spacing: 8) {
                Button {
                    pages.turn(.previous)
                } label: {
                    Label("Previous page", systemImage: "chevron.backward")
                }
                .disabled(pages.destination(.previous) == nil)
                .accessibilityIdentifier("page.previous")
                .help("Previous page (⌥⌘↑)")
                Text("\(index + 1) of \(count)")
                    .monospacedDigit()
                    .accessibilityLabel("Current page")
                    .accessibilityValue("\(index + 1) of \(count)")
                    .accessibilityIdentifier("page.current")
                    .fixedSize()
                Button {
                    pages.turn(.next)
                } label: {
                    Label("Next page", systemImage: "chevron.forward")
                }
                .disabled(pages.destination(.next) == nil)
                .accessibilityIdentifier("page.next")
                .help("Next page (⌥⌘↓)")
            }
            .accessibilityElement(children: .contain)
        }
    }
}
