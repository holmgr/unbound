import SwiftUI
import UnboundRendering

struct ReaderRecoveryBar: View {
    let reader: ReaderWindow
    let problem: ReaderProblem
    let focus: FocusState<ReaderScene.Focus?>.Binding

    private var missingFile: String? {
        guard reader.display.reading == nil, !reader.filesUnavailable,
            problem == .missing || problem == .permission, let id = reader.relinkTarget
        else { return nil }
        return reader.localItems.first { $0.id == id }?.name
    }

    var body: some View {
        let actions = reader.recoveryActions
        HStack(spacing: missingFile == nil ? 12 : 8) {
            Image(systemName: "exclamationmark.triangle")
                .imageScale(.large)
                .foregroundStyle(Color.libraryWarning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if let host = reader.reconnectHost {
                    Text(verbatim: host)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .statusAccessibility("open.publisher", in: reader, publisher: host) {
                            [decision = actions.decisionID] window in
                            guard window.recoveryActions.decisionID == decision, window.savedChange == nil,
                                window.libraryID == nil, window.linkDraft == nil
                            else { return nil }
                            return window.reconnectHost
                        }
                }
                if let name = missingFile {
                    ViewThatFits(in: .horizontal) {
                        Text("Locate \(name)").fixedSize()
                        Text(verbatim: name).lineLimit(1).truncationMode(.middle)
                    }
                    .font(.headline)
                    Text("Choose it to restore access.")
                        .font(.callout)
                        .foregroundStyle(Color.librarySecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("open.problem")
                } else if reader.savedOnline != nil {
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
                publisherAction("Open Online") { actions.current?.acceptOnline(offer) }
                    .focused(focus, equals: .recovery)
                    .accessibilityHint("Fetch a new copy. This version won’t be saved on this Mac.")
                    .accessibilityIdentifier("open.online")
            } else if let document = reader.relinkTarget {
                Button("Locate PDF…") { actions.current?.choosePDF(relinking: document) }
                    .focused(focus, equals: .recovery)
                    .accessibilityIdentifier("open.relink")
                Button("Try Again") { actions.retry() }
                    .accessibilityIdentifier("open.retry")
            } else if reader.canRetry {
                if problem == .missing || problem == .permission {
                    Button("Open PDF…") { actions.current?.choosePDF() }
                        .accessibilityIdentifier("open.choose")
                }
                if let storage = reader.openingStorageAction {
                    Button("Storage…") { if actions.current != nil { storage() } }
                        .accessibilityLabel("Download Storage…")
                        .accessibilityIdentifier("open.storage")
                }
                let reconnect = reader.reconnectHost != nil && problem == .publisher(.restricted)
                publisherAction(reconnect ? "Reconnect" : "Try Again") { actions.retry() }
                    .accessibilityLabel(reconnect ? "Reconnect" : "Try Again")
                    .focused(focus, equals: .recovery)
                    .accessibilityIdentifier("open.retry")
            } else {
                Button("Open PDF…") { actions.current?.choosePDF() }
                    .focused(focus, equals: .recovery)
            }
            Button {
                actions.current?.dismissProblem()
            } label: {
                Label("Dismiss", systemImage: "xmark")
                    .frame(width: 23, height: 24)
                    .contentShape(Rectangle())
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .accessibilityIdentifier("open.dismiss")
        }
        // A retained accessibility button must not inherit a new decision
        // when a peer change leaves the same explanation on screen.
        .id(actions.decisionID)
        // Let SwiftUI release the old focus target before restoring Try Again.
        .task(id: actions.decisionID) { [wasFocused = focus.wrappedValue == .recovery] in
            guard wasFocused else { return }
            await Task.yield()
            if !Task.isCancelled && reader.canRetry { focus.wrappedValue = .recovery }
        }
        .padding(.horizontal, missingFile == nil ? 18 : 14)
        .padding(.vertical, missingFile == nil ? 14 : 11)
        .background(Color.libraryWarning.opacity(missingFile == nil ? 0 : 0.055))
    }

    @ViewBuilder private func publisherAction(_ title: LocalizedStringKey, perform: @escaping () -> Void)
        -> some View
    {
        if reader.display.reading == nil, reader.publisherRecoveryDocument != nil {
            Button(action: perform) {
                Text(title)
                    .fontWeight(.semibold)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 31)
            }
            .buttonStyle(ResumeStyle())
        } else {
            Button(title, action: perform)
        }
    }
}
