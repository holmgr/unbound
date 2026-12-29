import SwiftUI
import UnboundCore
import UnboundRendering

/// Keep the decision inside the covered window. No menu title, restoration
/// identifier or secondary window needs to carry a revision date.
struct PreviousVersionsPanel: View {
    let reader: ReaderWindow
    let token: UUID
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var cancel: Bool
    @AccessibilityFocusState private var heading: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Previous Versions")
                    .font(.system(size: 24, weight: .semibold, design: .serif))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($heading)
                    .accessibilityIdentifier("previous.title")
                Spacer(minLength: 0)
                Button("Cancel") { reader.versions.dismissPrevious(token) }
                    .keyboardShortcut(.cancelAction)
                    .focused($cancel)
                    .accessibilityIdentifier("previous.cancel")
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .frame(maxWidth: 580)
            Divider()
            ViewThatFits(in: .vertical) {
                versions.fixedSize(horizontal: false, vertical: true)
                ScrollView { versions }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .accessibilityElement(children: .contain)
        .onAppear {
            cancel = true
            heading = true
        }
    }

    private var versions: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(
                "The version you choose will open here and the next time you open this link. Other windows keep their place."
            )
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("previous.explanation")
            if reader.link.status == .inspecting {
                ProgressView("Checking saved versions…")
                    .controlSize(.small)
            } else if reader.versions.previous.isEmpty {
                Text("This copy is no longer available. You can keep reading the current version.")
                    .accessibilityIdentifier("previous.empty")
            } else {
                ForEach(Array(reader.versions.previous.enumerated()), id: \.element.id) {
                    index, choice in
                    version(choice, index: index)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
        .frame(maxWidth: 580)
        .frame(maxWidth: .infinity)
    }

    private func version(_ choice: RevisionChoice, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "doc.text")
                    .font(.title2.weight(.light))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(index == 0 ? "Previous version" : "Earlier version")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Text("Verified \(choice.verifiedAt.formatted(date: .abbreviated, time: .standard))")
                        .font(.callout)
                        .foregroundStyle(.primary.opacity(contrast == .increased ? 1 : 0.8))
                        .accessibilityIdentifier("previous.verified.\(index)")
                }
            }
            switch choice.reuse {
            case .connectionRequired, .onlineOnly:
                Text("This copy needs verification. Unbound can only verify the publisher’s latest version.")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("previous.unavailable.\(index)")
            case .offline, .offlineUntil:
                if let question = reader.versions.previousMatch {
                    Text(explanation(question))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("previous.question")
                    PassageButtons(match: question) { resolution in
                        reader.returnToVersion(choice, from: token, resolution: resolution)
                    }
                    .disabled(!reader.versions.canReturn(to: choice))
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { actions(choice, index: index) }.fixedSize()
                    VStack(alignment: .leading, spacing: 8) { actions(choice, index: index) }
                }
                .disabled(!reader.versions.canReturn(to: choice))
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.045), in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.primary.opacity(contrast == .increased ? 0.55 : 0.12))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
    }

    private func explanation(_ match: PassageMatch) -> LocalizedStringKey {
        if case .missing(nil) = match {
            return "Unbound couldn’t match your passage. Choose where to start or cancel to keep reading."
        }
        return match.explanation
    }

    @ViewBuilder private func actions(_ choice: RevisionChoice, index: Int) -> some View {
        if choice.hasPreviousPosition {
            Button("Return to Last Position") {
                reader.returnToVersion(choice, from: token, resolution: .previousPosition)
            }
            .accessibilityHint("Resume where you left this version in this window.")
            .accessibilityIdentifier("previous.resume.\(index)")
        }
        if reader.versions.previousMatch == nil {
            Button("Match Current Passage") { reader.returnToVersion(choice, from: token) }
                .accessibilityHint(
                    "Return to this version at the current passage. You can choose if the match is unclear."
                )
                .accessibilityIdentifier("previous.match.\(index)")
        }
    }
}
