import SwiftUI
import UnboundCore
import UnboundRendering

struct LinkUpdateBar: View {
    let reader: ReaderWindow

    var body: some View {
        let review = reader.versions
        if let online = reader.link.onlineUpdate, let item = reader.link.item,
            !online.isDeferred, !reader.isOpening, reader.problem == nil
        {
            Divider()
            HStack(spacing: 10) {
                Image(systemName: "globe").accessibilityHidden(true)
                Text("Online-only update. Opens on page 1 without saving your place.")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("link.online.notice")
                Spacer(minLength: 0)
                Button("Later") { reader.link.change(.later(online), for: item) }
                    .help("Keep reading this copy and remember Later for this window")
                    .accessibilityIdentifier("link.online.later")
                OpenOnlineButton(reader: reader, offer: online)
            }
            .disabled(!reader.canViewUpdate)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(.primary.opacity(0.035))
        } else if let choice = review.update, !reader.isOpening, reader.problem == nil,
            !choice.isDeferred || review.match != nil || review.problem != nil
        {
            let actions = reader.linkUpdateActions(for: choice)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    if let match = review.match {
                        Text(match.explanation)
                            .accessibilityIdentifier("change.explanation")
                    } else if review.problem == .superseded {
                        Text("The update changed. Review it again before switching.")
                            .accessibilityIdentifier("link.update.superseded")
                    } else if review.problem == .unavailable {
                        Text("Couldn’t save Later. Retry to keep this choice.")
                            .accessibilityIdentifier("link.update.unsaved")
                    } else {
                        Label {
                            Text(
                                choice.reuse == .connectionRequired
                                    ? "Update available online." : "An updated PDF is available.")
                        } icon: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                        }
                        .accessibilityIdentifier("link.update.notice")
                    }
                    Spacer(minLength: 0)
                    if choice.isDeferred {
                        Button("Keep Reading", action: actions.keepReading)
                            .accessibilityIdentifier("link.update.keep")
                    } else if review.problem != .unavailable {
                        Button("Later", action: actions.later)
                            .help("Keep this version. Choose View Update in the File menu to switch later.")
                            .accessibilityIdentifier("link.update.later")
                    }
                    if review.match == nil, review.problem != .unavailable {
                        ViewLinkUpdate(reader: reader, choice: choice)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                if let match = review.match {
                    PassageButtons(match: match) { actions.accept($0) }
                }
            }
            // A retained accessibility button must not inherit the next answer.
            .id(actions.decisionID)
            .disabled(!reader.canViewUpdate)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(.primary.opacity(0.035))
        }
    }
}

struct ViewLinkUpdate: View {
    let reader: ReaderWindow
    let choice: RevisionChoice

    var body: some View {
        let online = choice.reuse == .connectionRequired
        let actions = reader.linkUpdateActions(for: choice)
        Button(online ? "Verify & View" : "View Update") { actions.accept() }
            .id(actions.decisionID)
            .disabled(!reader.canViewUpdate)
            .help(
                online
                    ? "Connect to the publisher to verify this update before switching."
                    : "Switch this window to the updated PDF (⇧⌘R)"
            )
            .accessibilityLabel(online ? "Verify and View Update" : "View Update")
            .accessibilityIdentifier("link.update.view")
    }
}

struct OpenOnlineButton: View {
    let reader: ReaderWindow
    let offer: OnlineUpdate

    var body: some View {
        Button("Open Online") { reader.acceptOnline(offer) }
            .disabled(!reader.canViewUpdate)
            .help("Fetch the online update and start at the beginning. Your place won’t be saved.")
            .accessibilityHint("Start at the beginning without saving a copy or your reading position.")
            .accessibilityIdentifier("link.online.open")
    }
}
