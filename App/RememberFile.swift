import SwiftUI
import UnboundCore
import UnboundRendering

struct FileAccessButton: View {
    let reader: ReaderWindow
    @State private var showsStatus = false

    @ViewBuilder
    var body: some View {
        let status = reader.filePositionStatus
        if reader.isRemembering || status == .saving {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("Saving reading position")
                .accessibilityIdentifier("file.saving")
        } else if status == .failed {
            Button {
                reader.display.progress.retry()
            } label: {
                Label("Retry Saving Position", systemImage: "exclamationmark.triangle")
            }
            .help("Couldn’t save your position. Try again.")
            .accessibilityIdentifier("file.retry")
        } else if status == .saved {
            Button {
                showsStatus.toggle()
            } label: {
                Label("Reading Position Saved", systemImage: "checkmark.circle")
            }
            .accessibilityIdentifier("file.saved")
            .help("Reading position saved on this Mac")
            .popover(isPresented: $showsStatus) {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Position saved", systemImage: "checkmark.circle")
                        .font(.headline)
                    Text(
                        "Open this PDF from Continue Reading to pick up where you left off. The file stays in its original location."
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    if let id = reader.rememberedDocument {
                        Divider()
                        Button("Forget This PDF…") {
                            showsStatus = false
                            reader.requestRemoval(id)
                        }
                        .accessibilityIdentifier("file.forget")
                    }
                }
                .frame(width: 248, alignment: .leading)
                .padding(18)
            }
        } else {
            let remember = reader.rememberAction
            Button {
                remember?()
            } label: {
                Label("Remember This PDF…", systemImage: "clock")
            }
            .help("Remember this PDF and your reading position (⌘S)")
            .accessibilityIdentifier("file.remember")
            .disabled(remember == nil)
        }
    }
}

/// Consult the key window at input time. A non-key window can still scroll or
/// reflow without taking over the preferred position for future opens.
struct ReaderFocus: NSViewRepresentable {
    let reader: ReaderWindow
    final class Anchor: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.contentView?.setAccessibilityLabel(String(localized: "Reader window"))
        }
    }

    func makeNSView(context: Context) -> NSView {
        let view = Anchor()
        view.setAccessibilityElement(false)
        reader.checkFocus { [weak view] in view?.window?.isKeyWindow == true }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
