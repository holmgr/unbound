import SwiftUI
import UnboundCore
import UnboundRendering

struct SaveRecoveryBar: View {
    let reader: ReaderWindow

    var body: some View {
        let recovery = reader.recovery
        if recovery.state != .clear {
            Divider()
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .accessibilityHidden(true)
                switch recovery.state {
                case .interrupted, .acknowledging:
                    Text("Saving may have been interrupted. Check your position and bookmarks.")
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("save.interrupted")
                    Spacer(minLength: 0)
                    if case .interrupted(let id) = recovery.state {
                        Button("Dismiss") { Task { await recovery.acknowledge(id) } }
                            .accessibilityHint("Dismiss the interrupted save notice.")
                            .accessibilityIdentifier("save.acknowledge")
                    } else {
                        Button("Dismiss") {}
                            .disabled(true)
                            .accessibilityValue("Dismissing")
                    }
                case .unavailable:
                    Text("Couldn’t check your saved positions and bookmarks. You can still open a local PDF.")
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("save.unavailable")
                    Spacer(minLength: 0)
                    Button("Try Again") { Task { await reader.checkLibrary() } }
                        .accessibilityHint("Check saved positions again.")
                        .accessibilityIdentifier("save.retry")
                case .clear: EmptyView()
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.primary.opacity(0.035))
        }
    }
}
