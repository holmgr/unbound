import SwiftUI
import UnboundCore

struct PrivateGate: View {
    let protection: WindowProtection
    let surface: PrivateWindowSurface
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var keyFocus: Action?
    @AccessibilityFocusState private var voiceFocus: Action?
    private enum Action: Hashable { case unlock, cancel, disclosure }

    var body: some View {
        Group {
            switch protection.state {
            case .locked(let issue): locked(issue)
            case .setup:
                ViewThatFits(in: .vertical) {
                    setup
                    ScrollView { setup.padding(.trailing, 12) }
                }
            case .authenticating:
                VStack(spacing: 20) {
                    ProgressView("Unlocking…").accessibilityIdentifier("private.progress")
                    cancel
                }
            case .unlocked: Color.clear
            }
        }
        .frame(maxWidth: 384)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .onChange(of: protection.state, initial: true) { _, state in
            switch state {
            case .locked:
                surface.showGate()
                keyFocus = .unlock
                voiceFocus = .unlock
            case .authenticating:
                keyFocus = .cancel
                voiceFocus = .cancel
            case .setup:
                keyFocus = .cancel
                voiceFocus = .disclosure
            case .unlocked:
                keyFocus = nil
                voiceFocus = nil
            }
        }
    }

    private func locked(_ issue: WindowProtection.Issue?) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "lock")
                .font(.system(size: 36, weight: .light))
                .accessibilityHidden(true)
            Text("Private Window")
                .font(.system(size: 28, weight: .semibold, design: .serif))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("private.title")
            Text("This window locks when you leave Unbound or after five minutes of inactivity.")
                .lineSpacing(3)
                .foregroundStyle(.primary.opacity(contrast == .increased ? 1 : 0.84))
                .fixedSize(horizontal: false, vertical: true)
            if let issue {
                Text(explanation(issue))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("private.issue")
            }
            Button("Unlock") { protection.unlock() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .focused($keyFocus, equals: .unlock)
                .accessibilityFocused($voiceFocus, equals: .unlock)
                .accessibilityHint(
                    issue.map(explanation) ?? "Use Touch ID or the login password for this Mac."
                )
                .accessibilityIdentifier("private.unlock")
                .padding(.top, 10)
            Button("Set Up Private Library…") { protection.showSetup() }
                .accessibilityIdentifier("private.setup")
        }
        .multilineTextAlignment(.center)
    }

    private func explanation(_ issue: WindowProtection.Issue) -> LocalizedStringKey {
        switch issue {
        case .cancelled: "Unlock cancelled. You can try again."
        case .unavailable where !WindowSession.hasPrivateKeychainIdentity:
            "This build can’t access the private library. Use a provisioned build with Keychain access."
        case .unavailable:
            "Couldn’t unlock. Try again, or set up your private library if this is your first time."
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Your private library")
                .font(.system(size: 25, weight: .semibold, design: .serif))
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($voiceFocus, equals: .disclosure)
            Text(
                "Unbound encrypts and keeps your saved private data on this Mac. Anyone who can use Touch ID or the login password for this account can unlock it."
            )
            .accessibilityIdentifier("private.access")
            Text(
                "The key stays on this Mac. Losing the key or resetting your login credentials can make saved data inaccessible."
            )
            .accessibilityIdentifier("private.loss")
            Text(
                "Files in Finder, ordinary copies, shared content and publisher records stay outside this protection. Publisher restrictions still apply."
            )
            .accessibilityIdentifier("private.limits")
            HStack {
                Spacer()
                cancel
                Button("Set Up and Unlock") { protection.approveSetup() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("private.approve")
            }
            .padding(.top, 4)
        }
        .lineSpacing(3)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var cancel: some View {
        Button("Cancel") { protection.cancel() }
            .keyboardShortcut(.cancelAction)
            .focused($keyFocus, equals: .cancel)
            .accessibilityFocused($voiceFocus, equals: .cancel)
            .accessibilityIdentifier("private.cancel")
    }
}
