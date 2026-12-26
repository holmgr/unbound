import SwiftUI
import UnboundCore
import UnboundRendering

struct LinkPanel: View {
    let reader: ReaderWindow
    let draft: LinkDraft
    @Environment(\.colorSchemeContrast) private var contrast

    private var detail: Color { Color.primary.opacity(contrast == .increased ? 1 : 0.8) }

    private var schedule: String {
        if draft.updates == .manualOnly {
            return String(localized: "For new links, check manually with Check for Changes (⌘R).")
        }
        if reader.session.scope == .protected {
            return String(
                localized:
                    "For new links, Unbound contacts the publisher on open and about once a day while the private window is unlocked."
            )
        }
        return String(
            localized:
                "For new links, Unbound contacts the publisher on open and about once a day while the app is running."
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "link")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Open URL").font(.system(size: 24, weight: .semibold, design: .serif))
                        .accessibilityAddTraits(.isHeader)
                    Text("Enter a public HTTPS link to a PDF.").foregroundStyle(detail)
                        .accessibilityIdentifier("link.instructions")
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                LinkAddressField(reader: reader, draft: draft)
                    .frame(height: 24)
                if let failure = draft.failure {
                    let message = failure.guidance
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange).accessibilityHidden(true)
                        Text(verbatim: message)
                            .accessibilityLabel("Address error")
                            .accessibilityValue(Text(verbatim: message))
                            .accessibilityIdentifier("link.error")
                    }
                    .onAppear { AccessibilityNotification.Announcement(message).post() }
                } else if let host = draft.host {
                    let name = String(localized: "Publisher · \(host)")
                    Text(verbatim: name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityLabel("Publisher")
                        .accessibilityValue(Text(verbatim: host))
                        .accessibilityIdentifier("link.host")
                } else {
                    Text("You’ll see the publisher here before connecting.")
                        .foregroundStyle(detail)
                        .accessibilityIdentifier("link.publisherHint")
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Toggle(
                    "Check for updates automatically",
                    isOn: Binding(
                        get: { draft.updates == .automatic },
                        set: { try? draft.choose($0 ? .automatic : .manualOnly) }
                    )
                )
                .accessibilityIdentifier("link.automatic")
                Text(verbatim: schedule)
                    .foregroundStyle(detail)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Update schedule")
                    .accessibilityValue(Text(verbatim: schedule))
                    .accessibilityIdentifier("link.schedule")
                Text(
                    "Existing links keep their settings. Unbound saves a copy on this Mac when the publisher allows it."
                )
                .foregroundStyle(detail)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("link.storageHint")
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { reader.dismissLink(draft) }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("link.cancel")
                Button("Open") { reader.submitLink(draft) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.text.isEmpty)
                    .accessibilityIdentifier("link.submit")
            }
        }
        .padding(22)
        .frame(width: 440)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Open URL")
        .accessibilityIdentifier("link.panel")
    }
}

extension LinkFailure {
    fileprivate var guidance: String {
        switch self {
        case .httpsRequired: String(localized: "Use a secure link beginning with https://")
        case .credentials: String(localized: "Remove the sign-in details and use a public link.")
        case .nonpublic: String(localized: "Use a public address outside your local network.")
        case .invalidLink: String(localized: "Check the address and enter a single PDF link.")
        case .resolutionFailed: String(localized: "Check the publisher’s address and try again.")
        }
    }
}
