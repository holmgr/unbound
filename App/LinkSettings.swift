import SwiftUI
import UnboundCore

struct LinkSettings: View {
    let link: WindowLink
    let item: UnboundCore.LibraryItem
    @Environment(\.colorSchemeContrast) private var contrast

    private var schedule: String {
        if link.scope == .protected {
            return String(
                localized: "Checks on open and about once a day while a private window is unlocked.")
        }
        return String(localized: "Checks on open and about once a day while Unbound is running.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if item.pinRequested || item.canPin {
                    Button {
                        link.change(.pin(!item.pinRequested), for: item)
                    } label: {
                        Label(
                            item.pinRequested ? "Remove Pin" : "Pin for Offline Reading",
                            systemImage: item.pinRequested ? "pin.slash" : "pin")
                    }
                    .accessibilityIdentifier("link.pin")
                }
                if item.pinRequested && !item.isPinned {
                    Text("Pin paused")
                        .accessibilityHint("Checks must succeed before this copy can be pinned again.")
                        .accessibilityIdentifier("link.pinPaused")
                }
                if link.isSavingSetting {
                    ProgressView().controlSize(.small).accessibilityLabel("Saving link settings")
                }
                Spacer(minLength: 0)
                if item.byteCount > 0 {
                    let amount = Int64(item.byteCount).formatted(
                        .byteCount(style: .file, spellsOutZero: false))
                    Text(verbatim: amount)
                        .font(.callout)
                        .accessibilityLabel("Download size")
                        .accessibilityValue(Text(verbatim: amount))
                        .accessibilityIdentifier("link.size")
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Toggle(
                    "Check automatically",
                    isOn: Binding(
                        get: { item.updates == .automatic },
                        set: { link.change(.updates($0 ? .automatic : .manualOnly), for: item) }
                    )
                )
                .toggleStyle(.checkbox)
                .accessibilityHint(Text(verbatim: schedule))
                .accessibilityIdentifier("link.scheduleChoice")
                Text(verbatim: schedule)
                    .font(.callout)
                    .foregroundStyle(Color.primary.opacity(contrast == .increased ? 1 : 0.8))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
                    .accessibilityIdentifier("link.scheduleDescription")
            }
            if let error = link.settingFailure {
                let message =
                    error == .changed
                    ? String(localized: "The saved copy changed. Review its offline status and try again.")
                    : String(localized: "Couldn’t save this setting. Check free space and try again.")
                Text(verbatim: message)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("link.settingError")
                    .onAppear { AccessibilityNotification.Announcement(message).post() }
            }
        }
        .disabled(link.isSavingSetting || link.settingFailure == .unavailable)
    }
}
