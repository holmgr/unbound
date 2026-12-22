import SwiftUI
import UnboundCore
import UnboundRendering

struct FileAccessButton: View {
    let reader: ReaderWindow
    @State private var showsStatus = false

    @ViewBuilder
    var body: some View {
        if reader.isRemembering || reader.display.progress.status == .saving {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("Saving reading position")
                .accessibilityIdentifier("file.saving")
        } else if reader.display.progress.status == .failed {
            Button {
                reader.display.progress.retry()
            } label: {
                Label("Retry Saving Position", systemImage: "exclamationmark.triangle")
            }
            .help("Couldn’t save your position. Try again.")
            .accessibilityIdentifier("file.retry")
        } else if reader.display.progress.status == .saved {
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
            Button {
                reader.confirmRemember = true
            } label: {
                Label("Remember This PDF…", systemImage: "clock")
            }
            .help("Remember this PDF and your reading position (⌘S)")
            .accessibilityIdentifier("file.remember")
            .disabled(!reader.canRemember)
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

struct ContinueReading: View {
    let items: [RememberedFile]
    let open: (UUID) -> Void
    let forget: (UUID) -> Void
    let showAll: () -> Void
    @State private var hovered: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Continue Reading")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                // A bordered control in this header can swallow the next row click
                // after Escape dismisses the saved revision panel on macOS 27.
                Button("Show All", action: showAll)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.primary)
                    .frame(minHeight: 24)
                    .help("Show Library (⌥⌘L)")
                    .accessibilityIdentifier("resume.all")
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
            ForEach(Array(items.prefix(4).enumerated()), id: \.element.id) { index, item in
                Button {
                    open(item.id)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "doc.text")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text(verbatim: item.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.forward")
                            .font(.caption.weight(.medium))
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                    .background(.primary.opacity(hovered == item.id ? 0.08 : 0), in: .rect(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .help(Text(verbatim: item.name))
                .accessibilityIdentifier("resume.file.\(index)")
                .contextMenu {
                    Button("Forget This PDF…", role: .destructive) { forget(item.id) }
                }
                .accessibilityAction(named: Text("Forget This PDF…")) { forget(item.id) }
                .onHover { inside in
                    if inside { hovered = item.id } else if hovered == item.id { hovered = nil }
                }
            }
        }
        .frame(maxWidth: 350)
    }
}
