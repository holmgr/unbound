import SwiftUI
import UnboundCore
import UnboundRendering

struct SavedChangePanel: View {
    let reader: ReaderWindow
    let notice: SavedChangeNotice
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let actions = reader.recoveryActions
        VStack(spacing: 0) {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 36, weight: .light))
                .accessibilityHidden(true)
                .padding(.bottom, 16)
            Text(title)
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("saved.title")
            if let file = reader.localItems.first(where: { $0.id == reader.relinkTarget }) {
                Text(verbatim: file.name)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.top, 6)
                    .documentHelp(file.name)
                    .statusAccessibility("saved.file", in: reader) {
                        [decision = actions.decisionID, document = file.id] window in
                        guard window.recoveryActions.decisionID == decision, window.savedChange != nil,
                            window.relinkTarget == document
                        else { return nil }
                        return window.localItems.first { $0.id == document }?.name
                    }
            }
            Text(explanation)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.primary.opacity(contrast == .increased ? 1 : 0.84))
                .lineSpacing(3)
                .padding(.top, 14)
                .accessibilityIdentifier("saved.explanation")
            Group {
                if case .choose(let match) = notice {
                    PassageButtons(match: match) { actions.acceptSavedChange($0) }
                } else {
                    Button("Open Updated PDF") { actions.acceptSavedChange() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("saved.accept")
                }
            }
            .padding(.top, 22)
            HStack(spacing: 14) {
                Button("Cancel") { actions.currentSavedFile?.dismissProblem() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("saved.cancel")
                if let document = reader.relinkTarget {
                    Button("Locate Original…") { actions.currentSavedFile?.choosePDF(relinking: document) }
                        .accessibilityIdentifier("saved.locate")
                }
            }
            .padding(.top, 12)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 384)
        .padding(24)
        .scrollablePrompt()
        .id(actions.decisionID)
    }

    private var title: LocalizedStringKey {
        switch notice {
        case .available: "This PDF has changed"
        case .superseded: "Review the latest change"
        case .choose: "Choose where to continue"
        }
    }

    private var explanation: LocalizedStringKey {
        switch notice {
        case .available:
            "The original PDF is no longer here. Your place is still saved. If you open the update, Unbound will look for the same passage and use this version next time."
        case .superseded:
            "The file or your saved position changed during review. Open the latest PDF to look for your passage again and use this version next time."
        case .choose(.ambiguous):
            "Choose a possible match or start at the beginning. Unbound will save your place for next time."
        case .choose(.missing(nil)):
            "Unbound couldn’t match your passage. Start at the beginning or locate the original PDF."
        case .choose(let match): match.explanation
        }
    }
}
