import SwiftUI
import UnboundCore

struct ReaderPageControls: View {
    let reading: ReadingSnapshot
    let jump: @MainActor (ReadingJump) -> Void

    var body: some View {
        let index = reading.anchor.page
        let count = reading.summary.pageCount
        HStack(spacing: 8) {
            Button {
                jump(.page(index - 1))
            } label: {
                Label("Previous page", systemImage: "chevron.backward")
            }
            .disabled(index == 0)
            .accessibilityIdentifier("page.previous")
            .help("Previous page (⌥⌘↑)")
            Text("\(index + 1) of \(count)")
                .monospacedDigit()
                .accessibilityLabel("Current page")
                .accessibilityValue("\(index + 1) of \(count)")
                .accessibilityIdentifier("page.current")
                .fixedSize()
            Button {
                jump(.page(index + 1))
            } label: {
                Label("Next page", systemImage: "chevron.forward")
            }
            .disabled(index + 1 >= count)
            .accessibilityIdentifier("page.next")
            .help("Next page (⌥⌘↓)")
        }
        .accessibilityElement(children: .contain)
    }
}
