import SwiftUI
import UnboundRendering

struct ReaderRecoveryBar: View {
    let reader: ReaderWindow
    let problem: ReaderProblem
    let focus: FocusState<ReaderScene.Focus?>.Binding

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .imageScale(.large)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if let host = reader.reconnectHost {
                    Text(verbatim: host)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityLabel("Publisher")
                        .accessibilityValue(Text(verbatim: host))
                        .accessibilityIdentifier("open.publisher")
                }
                if reader.savedOnline != nil {
                    Text("This PDF is now online only. Open it from the beginning without saving your place.")
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("open.onlineOnly")
                } else {
                    Text(problem.message)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("open.problem")
                }
            }
            Spacer(minLength: 4)
            if let offer = reader.savedOnline {
                Button("Open Online") { reader.acceptOnline(offer) }
                    .focused(focus, equals: .recovery)
                    .accessibilityHint("Fetch a new copy. This version won’t be saved on this Mac.")
                    .accessibilityIdentifier("open.online")
            } else if let document = reader.relinkTarget {
                Button("Locate PDF…") { reader.choosePDF(relinking: document) }
                    .focused(focus, equals: .recovery)
                    .accessibilityIdentifier("open.relink")
                Button("Try Again") { reader.retry() }
                    .accessibilityIdentifier("open.retry")
            } else if reader.canRetry {
                if let storage = reader.openingStorageAction {
                    Button("Storage…", action: storage)
                        .accessibilityLabel("Download Storage…")
                        .accessibilityIdentifier("open.storage")
                }
                let reconnect = reader.reconnectHost != nil && problem == .publisher(.restricted)
                Button(reconnect ? "Reconnect" : "Try Again") { reader.retry() }
                    .accessibilityLabel(reconnect ? "Reconnect" : "Try Again")
                    .focused(focus, equals: .recovery)
                    .accessibilityIdentifier("open.retry")
            } else {
                Button("Open PDF…", action: reader.choosePDF)
                    .focused(focus, equals: .recovery)
            }
            Button {
                reader.dismissProblem()
            } label: {
                Label("Dismiss", systemImage: "xmark")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .accessibilityIdentifier("open.dismiss")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }
}
