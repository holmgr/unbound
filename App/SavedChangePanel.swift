import SwiftUI
import UnboundCore
import UnboundRendering

struct SavedChangePanel: View {
    let reader: ReaderWindow
    let notice: SavedChangeNotice
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 36, weight: .light))
                .accessibilityHidden(true)
                .padding(.bottom, 16)
            Text(title)
                .font(.system(size: 24, weight: .semibold, design: .serif))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("saved.title")
            if let file = reader.localItems.first(where: { $0.id == reader.relinkTarget }) {
                Text(verbatim: file.name)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.top, 6)
                    .documentHelp(file.name)
                    .accessibilityIdentifier("saved.file")
            }
            Text(explanation)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.primary.opacity(contrast == .increased ? 1 : 0.84))
                .lineSpacing(3)
                .padding(.top, 14)
                .accessibilityIdentifier("saved.explanation")
            Group {
                if case .choose(let match) = notice {
                    PassageButtons(match: match) { reader.acceptSavedChange($0) }
                } else {
                    Button("Open Updated PDF") { reader.acceptSavedChange() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("saved.accept")
                }
            }
            .padding(.top, 22)
            HStack(spacing: 14) {
                Button("Cancel") { reader.dismissProblem() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("saved.cancel")
                if let document = reader.relinkTarget {
                    Button("Locate Original…") { reader.choosePDF(relinking: document) }
                        .accessibilityIdentifier("saved.locate")
                }
            }
            .padding(.top, 12)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 384)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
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
            "Your saved passage appears in several places. Choose the page to return to next time."
        case .choose(.missing(nil)):
            "Your passage isn’t in the update. You can start at the beginning or locate the previous PDF."
        case .choose(let match): match.explanation
        }
    }
}
