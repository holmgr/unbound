import SwiftUI
import UnboundCore
import UnboundRendering

extension DownloadLimit {
    var formatted: String { Int64(bytes).formatted(.byteCount(style: .file, spellsOutZero: false)) }
}

struct LibraryStoragePanel: View {
    let storage: LibraryStorage
    let token: UUID
    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var back: Bool
    @AccessibilityFocusState private var focus: Focus?
    private enum Focus { case heading, problem }

    var body: some View {
        Group {
            if let prompt = storage.prompt {
                StorageReview(storage: storage, prompt: prompt)
            } else {
                details
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                storage.back(token)
            } label: {
                Label("Library", systemImage: "chevron.backward")
                    .frame(minHeight: 26)
                    .contentShape(Rectangle())
            }
            .keyboardShortcut(.cancelAction)
            .focused($back)
            .buttonStyle(.plain)
            .accessibilityLabel("Back to Library")
            .accessibilityIdentifier("storage.back")
            .padding(.vertical, 16)
            Divider()
            ViewThatFits(in: .vertical) {
                information.fixedSize(horizontal: false, vertical: true)
                ScrollView { information }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: 510)
        .padding(.horizontal, 26)
        .onAppear {
            back = true
            focus = storage.problem == nil ? .heading : .problem
        }
        .onChange(of: storage.problem) { _, problem in
            if problem != nil { focus = .problem }
        }
    }

    private var information: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Download Storage")
                .font(.system(size: 24, weight: .semibold, design: .serif))
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($focus, equals: .heading)
                .accessibilityIdentifier("storage.title")
            if let usage = storage.usage, let total = usage.bytes, let limit = usage.limit {
                let amount = Int64(total).formatted(.byteCount(style: .file, spellsOutZero: false))
                let used = String(localized: "\(amount) of \(limit.formatted) used")
                VStack(alignment: .leading, spacing: 9) {
                    Text(verbatim: used)
                        .font(.body.weight(.medium))
                        .monospacedDigit()
                        .accessibilityLabel("Downloaded PDFs")
                        .accessibilityValue(Text(verbatim: used))
                        .accessibilityIdentifier("storage.total")
                    ProgressView(value: Double(min(total, limit.bytes)), total: Double(limit.bytes))
                        .progressViewStyle(.linear)
                        .tint(.primary)
                        .accessibilityHidden(true)
                }
                HStack {
                    Text("Download limit").accessibilityHidden(true)
                    Spacer()
                    Picker(
                        "Download limit",
                        selection: Binding(
                            get: { limit },
                            set: { value in
                                storage.review(value, from: token)
                            })
                    ) {
                        ForEach(options(including: limit), id: \.self) { value in
                            Text(verbatim: value.formatted).tag(value)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .disabled(storage.isChecking)
                    .accessibilityLabel("Download limit")
                    .accessibilityIdentifier("storage.limit")
                }
                Divider()
                Text(
                    "This limit covers all downloaded versions in this library. Unbound keeps up to two previous versions when space allows. Local PDFs don’t count."
                )
                .foregroundStyle(.primary.opacity(contrast == .increased ? 1 : 0.79))
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
                .accessibilityIdentifier("storage.policy")
            } else if storage.isChecking {
                ProgressView("Measuring downloads…")
                    .accessibilityIdentifier("storage.checking")
            }
            if let problem = storage.problem {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                    Text(verbatim: problem.message)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineSpacing(2)
                        .accessibilityFocused($focus, equals: .problem)
                        .accessibilityIdentifier("storage.problem")
                }
                if problem == .unavailable {
                    Button("Try Again") { storage.retry(token) }
                        .accessibilityIdentifier("storage.retry")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 20)
    }

    private func options(including limit: DownloadLimit) -> [DownloadLimit] {
        let options = DownloadLimit.presets
        if options.contains(limit) { return options }
        return (options + [limit]).sorted { $0.bytes < $1.bytes }
    }
}

extension LibraryStorage.Problem {
    fileprivate var message: String {
        switch self {
        case .insufficient:
            String(
                localized:
                    "The saved PDFs won’t fit. Choose a higher limit or return to Library and use Manage to remove downloads."
            )
        case .changed:
            String(
                localized:
                    "The downloads or limit changed in another window. Review the current amounts and try again."
            )
        case .cleanupPending:
            String(
                localized:
                    "The new limit is saved. Unbound will retry deleting unused files the next time this library opens."
            )
        case .unavailable:
            String(
                localized:
                    "Couldn’t read or save the storage settings. Check the available space on this Mac and try again."
            )
        }
    }
}

private struct StorageReview: View {
    let storage: LibraryStorage
    let prompt: LibraryStorage.Prompt
    @FocusState private var cancel: Bool
    @AccessibilityFocusState private var heading: Bool

    private var consequence: String {
        prompt.willReclaim
            ? String(
                localized:
                    "Unbound will remove older versions to make room. Current and open versions, deferred updates and unsaved work are protected. If they don’t fit, nothing will change."
            )
            : String(
                localized:
                    "The new limit will apply to all linked PDFs in this library. Local PDFs won’t be affected."
            )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Set a \(prompt.limit.formatted) limit?")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($heading)
                .accessibilityIdentifier("storage.question")
            Text(verbatim: consequence)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
                .accessibilityIdentifier("storage.consequence")
            HStack {
                if storage.isSaving {
                    ProgressView().controlSize(.small).accessibilityLabel("Saving download limit")
                }
                Spacer()
                Button("Cancel") { storage.cancel(prompt.id) }
                    .keyboardShortcut(.cancelAction)
                    .focused($cancel)
                    .accessibilityIdentifier("storage.cancel")
                Button("Set Limit") { storage.confirm(prompt.id) }
                    .accessibilityIdentifier("storage.confirm")
            }
            .disabled(storage.isSaving)
        }
        .padding(28)
        .frame(maxWidth: 444)
        .onAppear {
            cancel = true
            heading = true
        }
    }
}
