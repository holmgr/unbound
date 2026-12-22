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
    let reader: ReaderWindow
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
                Button(action: reader.showLibrary) {
                    Text("Show All")
                        .frame(minHeight: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.primary)
                .help("Show Library (⌥⌘L)")
                .accessibilityIdentifier("resume.all")
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
            ForEach(Array(reader.library.recents.enumerated()), id: \.element.id) { index, item in
                switch item {
                case .file(let file):
                    recent(file.id, name: file.name, icon: "doc.text") {
                        reader.reopenLocal(file.id)
                    }
                    .accessibilityIdentifier("resume.file.\(index)")
                    .contextMenu {
                        Button("Forget This PDF…", role: .destructive) { reader.requestRemoval(file.id) }
                    }
                    .accessibilityAction(named: Text("Forget This PDF…")) { reader.requestRemoval(file.id) }
                case .link(let link):
                    recent(link.id, name: link.displayName, icon: "link") {
                        reader.openEntry(link)
                    }
                    .accessibilityLabel(Text(verbatim: link.displayName))
                    .accessibilityValue(Text("Linked PDF, \(link.host ?? "")"))
                    .accessibilityIdentifier("resume.link.\(index)")
                }
            }
        }
        .frame(maxWidth: 350)
    }

    private func recent(_ id: UUID, name: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .frame(width: 18)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(verbatim: name)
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
            .background(.primary.opacity(hovered == id ? 0.08 : 0), in: .rect(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .documentHelp(name)
        .onHover { inside in
            if inside { hovered = id } else if hovered == id { hovered = nil }
        }
    }
}
