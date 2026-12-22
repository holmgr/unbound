import SwiftUI
import UnboundRendering

struct WelcomeView: View {
    @Environment(\.colorSchemeContrast) private var contrast

    let reader: ReaderWindow

    var body: some View {
        let recents = !reader.localItems.isEmpty
        let icon: CGFloat = recents ? 68 : 104
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: icon, height: icon)
                .accessibilityHidden(true)
            Text("Unbound")
                .font(.system(size: 36, weight: .semibold, design: .serif))
                .accessibilityIdentifier("welcome.title")
                .accessibilityAddTraits(.isHeader)
            if !recents {
                Text("PDFs, made for reading.")
                    .font(.title3)
                    .foregroundStyle(.primary.opacity(contrast == .increased ? 1 : 0.8))
            }
            Button(action: reader.choosePDF) {
                Label("Open PDF…", systemImage: "folder")
                    .frame(minWidth: 128)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityIdentifier("welcome.open")
            .help("Choose a PDF to read (⌘O)")
            .padding(.top, recents ? 4 : 16)
            if reader.filesUnavailable {
                Text("Recent PDFs couldn’t be loaded.")
                Button("Try Again") { Task { await reader.loadRecentFiles() } }
            } else if recents {
                ContinueReading(items: reader.localItems) { id in reader.reopenLocal(id) }
                    .padding(.top, 14)
            }
        }
        .padding(recents ? 16 : 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}
