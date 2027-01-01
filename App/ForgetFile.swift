import SwiftUI
import UnboundRendering

extension FileRemoval {
    var sheetDismissal: @MainActor (Prompt?) -> Void {
        // Observe the prompt when SwiftUI builds the binding, even before the first review.
        let token = prompt?.id
        return { [weak self] value in
            guard value == nil, let token else { return }
            self?.cancel(token)
        }
    }
}

struct ForgetFile: View {
    let removal: FileRemoval
    let token: UUID

    var body: some View {
        if let prompt = removal.prompt, prompt.id == token {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 26, weight: .light))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Forget this PDF?")
                            .font(.title3.bold())
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("forget.title")
                        if let name = prompt.name {
                            Text(verbatim: name)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .documentHelp(name)
                                .accessibilityIdentifier("forget.name")
                        }
                    }
                }
                Text(
                    "Unbound will close this PDF in every window using this library and delete all its data from this library, including saved positions, preferences and file access. The PDF in Finder will stay where it is."
                )
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
                .accessibilityIdentifier("forget.explanation")
                if removal.state == .unsaved {
                    Label(
                        "This PDF has unsaved changes. Cancel and finish saving in the window where you made them.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("forget.unsaved")
                } else if removal.state == .changed {
                    Label(
                        "The saved information changed. Cancel and review this PDF again before forgetting it.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("forget.changed")
                } else if removal.state == .unavailable {
                    Label(
                        "Couldn’t load the saved information. Cancel and try again.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("forget.unavailable")
                } else if removal.failed {
                    Label(
                        "Couldn’t remove the saved information. Check available storage and try again.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("forget.failure")
                }
                HStack {
                    if removal.state == .checking {
                        ProgressView().controlSize(.small).accessibilityLabel("Checking saved information")
                    } else if removal.isRemoving {
                        ProgressView().controlSize(.small).accessibilityLabel("Forgetting PDF")
                    }
                    Spacer()
                    CancelRemoval { removal.cancel(token) }
                        // Restore keyboard focus after a disabled confirmation,
                        // even when Forget PDF disappears from the sheet.
                        .id(removal.isRemoving)
                        .accessibilityIdentifier("forget.cancel")
                    if removal.state == .ready || removal.state == .failed || removal.isRemoving {
                        Button(role: .destructive) {
                            removal.confirm(token)
                        } label: {
                            Text(removal.failed ? "Try Again" : "Forget PDF")
                        }
                        .accessibilityIdentifier("forget.confirm")
                    }
                }
                .disabled(removal.isRemoving)
            }
            .padding(22)
            .frame(width: 384)
            .interactiveDismissDisabled(removal.isRemoving)
        }
    }
}
