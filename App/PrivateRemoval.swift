import SwiftUI
import UnboundCore

/// One question at a time for the shared private library. A retry before
/// commit always returns to confirmation and a new device-owner challenge.
@MainActor @Observable
final class PrivateRemovalPanel {
    enum Step: Equatable { case confirm, working, failed, incomplete, checking, unavailable }
    private var owner: WindowProtection?
    private var step: Step? {
        didSet { decision = UUID() }
    }
    fileprivate private(set) var decision = UUID()
    private var grant: SessionPermit?
    private(set) var completion = UUID()

    func step(for window: WindowProtection) -> Step? {
        if owner == nil, case .locked = window.state { return step }
        if step == .confirm, let grant, (try? grant.check()) == nil { return nil }
        return owner === window ? step : nil
    }

    func dismissUnlockedQuestion(_ window: WindowProtection) {
        guard step == .confirm, grant != nil else { return }
        dismiss(window)
    }

    // The same window can ask again before SwiftUI replaces the old buttons.
    func action(
        for window: WindowProtection, step expected: Step, _ perform: @escaping @MainActor () -> Void
    ) -> @MainActor () -> Void {
        let id = decision
        return {
            guard self.decision == id, self.step(for: window) == expected else { return }
            perform()
        }
    }

    func canAsk(_ window: WindowProtection) -> Bool {
        guard step == nil, !window.session.isClosed else { return false }
        switch window.state {
        case .unlocked, .locked: return true
        case .authenticating, .setup: return false
        }
    }

    func ask(_ window: WindowProtection) {
        guard canAsk(window) else { return }
        if window.state == .unlocked {
            guard let permit = try? window.session.permit() else { return }
            grant = permit
        }
        owner = window
        step = .confirm
    }

    func dismiss(_ window: WindowProtection) {
        guard owner === window, step != .working else { return }
        owner = nil
        grant = nil
        step = nil
    }

    private func probe(_ store: LibraryStore) async -> Step? {
        do {
            return try await store.hasRetiredPrivateLibrary() ? .incomplete : nil
        } catch {
            return .unavailable
        }
    }

    func checkRecovery(_ reading: PrivateReading) async {
        guard step == nil else { return }
        let start = completion
        let result = await probe(reading.store)
        guard !Task.isCancelled, step == nil, start == completion, case .locked = reading.protection.state
        else { return }
        step = result
    }

    func retry(_ reading: PrivateReading) {
        let window = reading.protection
        guard !window.session.isClosed else { return }
        if owner === window, step == .failed {
            dismiss(window)
            ask(window)
            return
        }
        guard owner == nil, case .locked = window.state else { return }
        if step == .unavailable {
            step = .checking
            Task { step = await probe(reading.store) }
            return
        }
        // After the durable rename only the retired library may be touched.
        // Another process may already have finished and set up a new one.
        guard step == .incomplete else { return }
        step = .working
        Task {
            do {
                try await reading.finishRemoval(reading.store)
                if try await reading.store.privateRemovalFinished() { completion = UUID() }
                step = nil
            } catch {
                step = .incomplete
            }
        }
    }

    func confirm(_ window: WindowProtection) {
        guard owner === window, step == .confirm, !window.session.isClosed else { return }
        step = .working
        Task {
            do {
                if let grant {
                    self.grant = nil
                    guard (try? window.session.validate(grant)) != nil else { throw ReadingError.cancelled }
                }
                try await window.session.removePrivateLibrary(confirmed: true)
                completion = UUID()
                step = nil
            } catch ReadingError.cancelled {
                step = nil
            } catch PrivateRemovalFailure.incomplete {
                owner = nil
                step = .incomplete
            } catch {
                step = .failed
            }
            if window.session.isClosed, step != .incomplete { step = nil }
            if step == nil { owner = nil }
        }
    }
}

struct PrivateRemovalView: View {
    let panel: PrivateRemovalPanel
    let reading: PrivateReading
    private var protection: WindowProtection { reading.protection }
    let step: PrivateRemovalPanel.Step
    @AccessibilityFocusState private var announcement: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch step {
            case .working, .checking:
                ProgressView(step == .working ? "Removing private library…" : "Checking private library…")
                    .accessibilityFocused($announcement)
                    .accessibilityIdentifier("private.remove.progress")
            case .confirm:
                title("Remove Private Library?")
                Text(
                    "This permanently removes all private downloads, links, bookmarks, reading positions and the encryption key from this Mac. All private windows will lock."
                )
                .accessibilityIdentifier("private.remove.scope")
                Text(
                    "Original PDFs in Finder, copies in your ordinary library, publishers’ records and backups are unaffected."
                )
                .accessibilityIdentifier("private.remove.limits")
                Text("You’ll need Touch ID or your Mac login password. This can’t be undone.")
                HStack {
                    Spacer()
                    cancel
                    Button(
                        "Remove Private Library", role: .destructive,
                        action: panel.action(for: protection, step: step) { panel.confirm(protection) }
                    )
                    .accessibilityIdentifier("private.remove.confirm")
                }
            case .failed, .incomplete, .unavailable:
                title(step == .unavailable ? "Couldn’t Check Private Library" : "Removal Incomplete")
                if step == .unavailable {
                    Text("Check that storage is available on this Mac, then try again.")
                } else if step == .incomplete {
                    Text(
                        "Removal started but couldn’t finish. Try again before setting up a private library.")
                } else {
                    Text(
                        "Check that you can authenticate on this Mac and close other copies of Unbound. Then try again."
                    )
                }
                HStack {
                    Spacer()
                    if step == .failed { cancel }
                    Button(
                        "Try Again",
                        action: panel.action(for: protection, step: step) { panel.retry(reading) }
                    )
                    .keyboardShortcut(step == .failed ? nil : .defaultAction)
                    .accessibilityIdentifier("private.remove.retry")
                }
            }
        }
        .lineSpacing(3)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: step, initial: true) { _, step in
            announcement = true
        }
        // SwiftUI can coalesce a dismissal and a new question into one
        // update. Retire the old accessibility buttons in either layout.
        .id(panel.decision)
    }

    private func title(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.title2.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($announcement)
            .accessibilityIdentifier("private.remove.title")
    }

    private var cancel: some View {
        CancelRemoval(dismiss: panel.action(for: protection, step: step) { panel.dismiss(protection) })
            .accessibilityIdentifier("private.remove.cancel")
    }
}

struct CancelRemoval: View {
    let dismiss: @MainActor () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        Button("Cancel", role: .cancel, action: dismiss)
            .keyboardShortcut(.defaultAction)
            .background(RemovalEscape(dismiss: dismiss))
            .focusable(true, interactions: .edit)
            .focused($focused)
            .task {
                await Task.yield()
                if !Task.isCancelled { focused = true }
            }
    }
}

/// SwiftUI gives a button only one key equivalent. Keep Return on the
/// native default button and route Escape within this window only.
private struct RemovalEscape: NSViewRepresentable {
    let dismiss: @MainActor () -> Void

    final class Target: NSView {
        var isEnabled = true
        var dismiss: (@MainActor () -> Void)?

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard isEnabled, event.charactersIgnoringModifiers == "\u{1B}",
                event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
            else { return false }
            dismiss?()
            return true
        }
    }

    func makeNSView(context: Context) -> Target {
        let target = Target()
        target.setAccessibilityElement(false)
        return target
    }

    func updateNSView(_ view: Target, context: Context) {
        view.dismiss = dismiss
        view.isEnabled = context.environment.isEnabled
    }
}
