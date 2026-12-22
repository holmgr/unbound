import SwiftUI
import UnboundRendering
import UniformTypeIdentifiers

struct WelcomeView: View {
    @Environment(\.colorSchemeContrast) private var contrast

    let reader: ReaderWindow

    private func icon(size: CGFloat) -> some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private func heading(size: CGFloat) -> some View {
        Text("Unbound")
            .font(.system(size: size, weight: .semibold, design: .serif))
            .accessibilityIdentifier("welcome.title")
            .accessibilityAddTraits(.isHeader)
    }

    var body: some View {
        let recents = !reader.localItems.isEmpty
        VStack(spacing: 10) {
            ViewThatFits(in: .vertical) {
                VStack(spacing: 10) {
                    icon(size: recents ? 68 : 104)
                    heading(size: 36)
                }
                HStack(spacing: 10) {
                    icon(size: 36)
                    heading(size: 26)
                }
            }
            .layoutPriority(-1)
            if !recents {
                Text("PDFs, made for reading.")
                    .font(.title3)
                    .foregroundStyle(.primary.opacity(contrast == .increased ? 1 : 0.8))
            }
            HStack(spacing: 12) {
                Button(action: reader.choosePDF) {
                    Label("Open PDF…", systemImage: "folder")
                        .frame(minWidth: 112)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("welcome.open")
                .accessibilityHint("Choose a PDF to read (⌘O)")
                Button {
                    reader.enterLink()
                } label: {
                    Label("Open URL…", systemImage: "link")
                        .frame(minWidth: 112)
                }
                .disabled(!reader.canEnterLink)
                .accessibilityIdentifier("welcome.link")
                .accessibilityHint("Enter a public PDF link (⇧⌘O) or paste one here (⌘V)")
            }
            .controlSize(.large)
            .padding(.top, recents ? 4 : 16)
            if reader.filesUnavailable && reader.recovery.state != .unavailable {
                Text("Recent PDFs couldn’t be loaded.")
                Button("Try Again") { Task { await reader.loadRecentFiles() } }
            } else if recents {
                ContinueReading(
                    items: reader.localItems, open: { reader.reopenLocal($0) },
                    forget: { reader.requestRemoval($0) }, showAll: reader.showLibrary
                )
                .padding(.top, 14)
            }
        }
        .padding(recents ? 16 : 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .onPasteCommand(of: [.plainText, .url]) { providers in
            reader.pasteLink(providers)
        }
    }
}
