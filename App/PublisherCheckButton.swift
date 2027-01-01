import SwiftUI
import UnboundCore
import UnboundRendering

extension CheckFailure {
    var summary: String {
        switch self {
        case .notFound: String(localized: "Publisher couldn’t find PDF")
        case .invalidPDF: String(localized: "Invalid PDF")
        case .interrupted: String(localized: "Interrupted")
        case .timedOut: String(localized: "Timed out")
        case .offline: String(localized: "No connection")
        case .downloadLimit: String(localized: "Download limit reached")
        case .outOfSpace: String(localized: "Disk full")
        case .storage: String(localized: "Storage issue")
        case .policy: String(localized: "Check blocked")
        case .unavailable: String(localized: "Check failed")
        }
    }

    var explanation: String {
        switch self {
        case .notFound:
            String(localized: "The publisher couldn’t find the PDF. Check whether the address has changed.")
        case .invalidPDF:
            String(
                localized: "The publisher didn’t return a readable PDF. Check the link or try again later.")
        case .interrupted:
            String(localized: "The download stopped before the check finished. Try again when you’re ready.")
        case .timedOut:
            String(localized: "The publisher took too long to respond. Check your connection and try again.")
        case .offline:
            String(localized: "Unbound couldn’t reach the publisher. Try again when you’re online.")
        case .downloadLimit:
            String(localized: "Raise the limit or remove other downloads, then check again.")
        case .outOfSpace:
            String(localized: "Free up space on this Mac, then check again.")
        case .storage:
            String(localized: "The check couldn’t be saved. Check your storage and try again.")
        case .policy:
            String(
                localized:
                    "The connection or response couldn’t be used. Check the link and try a different network."
            )
        case .unavailable:
            String(localized: "The publisher couldn’t be checked. Try again later.")
        }
    }
}

struct PublisherCheckButton: View {
    let reader: ReaderWindow

    var body: some View {
        let link = reader.link
        HStack(spacing: 8) {
            if link.publisherCheckInProgress {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("Checking…")
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Checking for changes")
                .accessibilityIdentifier("link.checking")
                if link.isChecking {
                    Button("Cancel") { link.cancelCheck() }
                        .accessibilityLabel("Cancel Check")
                        .accessibilityIdentifier("link.cancelCheck")
                }
            } else if let failure = link.failure, link.canCheck {
                Text(verbatim: failure.summary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Last check")
                    .accessibilityValue(Text(verbatim: failure.summary))
                    .accessibilityHint(Text(verbatim: failure.explanation))
                    .accessibilityIdentifier("link.failure")
                Button("Try Again", action: reader.checkForChanges)
                    .fixedSize()
                    .disabled(!reader.canCheckForChanges)
                    .accessibilityHint("Check the publisher again.")
                    .accessibilityIdentifier("link.tryAgain")
            } else if link.canCheck {
                Button(action: reader.checkForChanges) {
                    Label("Check for Changes", systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                }
                .disabled(!reader.canCheckForChanges)
                .help("Check for Changes (⌘R)")
                .accessibilityIdentifier("link.check")
            }
        }
        .controlSize(.small)
    }
}
