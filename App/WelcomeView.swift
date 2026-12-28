import SwiftUI
import UnboundRendering
import UniformTypeIdentifiers

extension EnvironmentValues {
    // Standalone hosts without a window toolbar keep the same commands inline.
    @Entry var usesWindowToolbar = false
}

struct OpenPDFControls: View {
    let reader: ReaderWindow
    var prominent = false

    var body: some View {
        Group {
            if prominent {
                file.buttonStyle(.borderedProminent)
            } else {
                file
            }
            link
        }
        .labelStyle(.titleAndIcon)
    }

    var link: some View {
        Button {
            reader.enterLink()
        } label: {
            Label("Open URL…", systemImage: "link")
                .frame(minWidth: prominent ? 112 : nil, minHeight: prominent ? nil : 24)
                .contentShape(Rectangle())
        }
        .disabled(!reader.canEnterLink)
        .accessibilityIdentifier("welcome.link")
        .accessibilityHint("Enter a public PDF link (⇧⌘O) or paste one here (⌘V)")
    }

    var file: some View {
        Button(action: reader.choosePDF) {
            Label("Open PDF…", systemImage: "folder")
                .frame(minWidth: prominent ? 112 : nil, minHeight: prominent ? nil : 24)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("welcome.open")
        .accessibilityHint("Choose a PDF to read (⌘O)")
    }
}

struct WelcomeView: View {
    let reader: ReaderWindow
    let visible: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let recents = reader.library.recents
        VStack(spacing: 0) {
            if (reader.filesUnavailable || reader.library.linksUnavailable)
                && reader.recovery.state != .unavailable
            {
                ListingProblem(reader: reader, token: nil)
            }
            if let first = recents.first {
                ContinueReading(
                    reader: reader, featured: first, others: Array(recents.dropFirst()), visible: visible)
            } else {
                empty
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .onPasteCommand(of: [.plainText, .url]) { providers in
            reader.pasteLink(providers)
        }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            ViewThatFits(in: .vertical) {
                VStack(spacing: 10) {
                    icon(size: 104)
                    heading(size: 36)
                }
                HStack(spacing: 10) {
                    icon(size: 36)
                    heading(size: 26)
                }
            }
            .layoutPriority(-1)
            Text("PDFs, made for reading.")
                .font(.title3.weight(.medium))
                .accessibilityIdentifier("welcome.subtitle")
            HStack(spacing: 12) { OpenPDFControls(reader: reader, prominent: true) }
                .controlSize(.large)
                .padding(.top, 14)
            if !reader.filesUnavailable && !reader.library.linksUnavailable
                && reader.recovery.state != .unavailable
            {
                Text("Choose Remember This PDF while reading to pick up where you left off.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(contrast == .increased ? .primary : Color.librarySecondary)
                    .frame(maxWidth: 330)
                    .padding(.top, 8)
                    .accessibilityIdentifier("welcome.remember")
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func icon(size: CGFloat) -> some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private func heading(size: CGFloat) -> some View {
        Text("Unbound")
            .font(.system(size: size, weight: .semibold, design: .serif))
            .accessibilityIdentifier("welcome.title")
            .accessibilityAddTraits(.isHeader)
    }
}

struct ListingProblem: View {
    let reader: ReaderWindow
    let token: UUID?
    var centered = false
    var focus: FocusState<LibraryPanel.Focus?>.Binding?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if centered {
            ContentUnavailableView {
                Label {
                    if reader.library.source == .all {
                        Text("Library Incomplete").foregroundStyle(.primary)
                    } else {
                        Text("Source Unavailable").foregroundStyle(.primary)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.libraryWarning)
                }
                .accessibilityIdentifier("library.partial")
            } description: {
                reason.foregroundStyle(contrast == .increased ? .primary : Color.librarySecondary)
            } actions: {
                retry
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(Color.libraryWarning)
                    .accessibilityHidden(true)
                reason
                Spacer(minLength: 0)
                retry
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
            .background(Color.libraryWarning.opacity(0.06))
        }
    }

    private var reason: Text {
        if reader.filesUnavailable && reader.library.linksUnavailable {
            Text("Saved PDFs couldn’t be loaded.")
        } else if reader.filesUnavailable {
            Text("PDFs on this Mac couldn’t be loaded.")
        } else {
            Text("Linked PDFs couldn’t be loaded.")
        }
    }

    @ViewBuilder private var retry: some View {
        let button = Button("Try Again", action: retryListing)
            .accessibilityIdentifier(reader.filesUnavailable ? "library.retry" : "library.retryLinks")
        if let focus {
            button
                .focusable(true, interactions: .edit)
                .focused(focus, equals: .retry)
                .focusEffectDisabled()
                .overlay {
                    if focus.wrappedValue == .retry {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(Color.libraryAction, lineWidth: 2)
                            .allowsHitTesting(false)
                    }
                }
                .onKeyPress(.space, phases: .down) { key in
                    guard key.modifiers.isEmpty else { return .ignored }
                    retryListing()
                    return .handled
                }
        } else {
            button
        }
    }

    private func retryListing() {
        Task {
            guard reader.libraryID == token else { return }
            await reader.checkLibrary()
        }
    }
}
