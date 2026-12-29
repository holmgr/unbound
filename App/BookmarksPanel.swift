import SwiftUI
import UnboundCore
import UnboundRendering

struct BookmarksPanel: View {
    let reader: ReaderWindow
    let token: UUID
    private var model: WindowBookmarks { reader.bookmarks }
    @AccessibilityFocusState private var heading: Bool
    @FocusState private var listFocus: Bool
    @FocusState private var removeFocus: Bool
    @State private var selection: UUID?
    @State private var bookmarkNumbers: [UUID: Int] = [:]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Bookmarks")
                    .font(.system(size: 24, weight: .semibold, design: .serif))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($heading)
                    .accessibilityIdentifier("bookmarks.title")
                Spacer(minLength: 0)
                if model.state == .ready && !model.entries.isEmpty { add }
                dismissal
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .frame(maxWidth: 580)
            Divider()
            if model.state == .ready && !model.entries.isEmpty {
                bookmarks
            } else {
                ViewThatFits(in: .vertical) {
                    notice.fixedSize(horizontal: false, vertical: true)
                    ScrollView { notice }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .accessibilityElement(children: .contain)
        .onChange(of: model.entries.map(\.id), initial: true) {
            numberRepeatedLocations()
        }
        .onChange(of: model.state, initial: true) {
            if model.state == .ready && !model.entries.isEmpty {
                if !model.entries.contains(where: { $0.id == selection }) {
                    selection = model.entries.first?.id
                }
            } else {
                listFocus = false
                heading = true
            }
        }
    }

    @ViewBuilder private var dismissal: some View {
        switch model.state {
        case .confirmRemoval: EmptyView()
        case .choose:
            Button("Cancel") { model.back(from: token) }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("bookmarks.cancel")
        default:
            if !model.hasPendingWrites {
                Button(model.state == .permission ? "Cancel" : "Done") { model.dismiss(token) }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("bookmarks.done")
            }
        }
    }

    @ViewBuilder private var add: some View {
        if reader.allowsBookmarksOnDisplayedVersion {
            Button("Add Bookmark") {
                guard reader.allowsBookmarksOnDisplayedVersion else { return }
                model.add(from: token)
            }
            .keyboardShortcut(model.entries.isEmpty ? .defaultAction : nil)
            .accessibilityIdentifier("bookmarks.add")
        } else {
            Text("Can’t add bookmarks")
                .accessibilityIdentifier("bookmarks.restricted")
        }
    }

    private var notice: some View {
        VStack(alignment: .leading, spacing: 16) { message }
            .lineSpacing(3)
            .padding(22)
            .frame(maxWidth: 580, alignment: .leading)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var message: some View {
        switch model.state {
        case .permission:
            Text("Remember this PDF?").font(.title3.bold())
            Text(
                "Unbound needs permission to reopen this file and save your place. Bookmarks stay on this Mac. The PDF stays unchanged."
            )
            Button("Remember and Add Bookmark") { reader.rememberAndBookmark(from: token) }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("bookmarks.remember")
        case .ready:
            Text("No bookmarks yet").font(.title3.bold())
                .accessibilityIdentifier("bookmarks.empty")
            if reader.allowsBookmarksOnDisplayedVersion {
                Text("Add a bookmark to return to this spot later.")
                add
            } else {
                Text("You can’t add bookmarks to this version.")
                    .accessibilityIdentifier("bookmarks.restricted")
            }
        case .confirmRemoval(let question):
            if let entry = model.target {
                Text("Remove this bookmark?").font(.title3.bold())
                Text(verbatim: location(entry)).accessibilityIdentifier("bookmarks.target")
                Text("This removes the bookmark from all windows. Your reading position will stay the same.")
                HStack {
                    Spacer()
                    CancelRemoval { model.back(from: token) }
                        .onKeyPress(.tab, phases: .down) { key in
                            guard key.modifiers.isEmpty else { return .ignored }
                            removeFocus = true
                            return .handled
                        }
                        .accessibilityIdentifier("bookmarks.cancel")
                    Button("Remove Bookmark", role: .destructive) {
                        model.confirmRemoval(question, from: token)
                    }
                    .focusable(true, interactions: .edit)
                    .focused($removeFocus)
                    .onKeyPress(.space, phases: .down) { key in
                        guard key.modifiers.isEmpty else { return .ignored }
                        model.confirmRemoval(question, from: token)
                        return .handled
                    }
                    .accessibilityIdentifier("bookmarks.confirm")
                }
            }
        case .choose(let match):
            if let entry = model.target {
                Text("Choose where to read").font(.title3.bold())
                    .accessibilityIdentifier("bookmarks.choice")
                Text(
                    match == .missing(section: nil)
                        ? "Unbound couldn’t match the bookmarked passage. Start at the beginning or cancel to keep your place."
                        : match.explanation
                )
                .accessibilityIdentifier("bookmarks.explanation")
                Text("Your original bookmark will stay unchanged.")
                PassageButtons(match: match) { model.visit(entry, from: token, resolution: $0) }
            }
        case .failed(let reason):
            Text(problem(reason)).accessibilityIdentifier("bookmarks.problem")
            if reader.bookmarkDestinationForgotten {
                Text("The other PDF was forgotten. Retry or discard this bookmark change.")
                    .accessibilityIdentifier("bookmarks.withdrawn")
            } else if reader.problem == .bookmark && reader.canRetry {
                Text("Retry or discard the change to continue opening the PDF.")
            }
            HStack {
                if reason != .restricted {
                    Button("Retry") {
                        guard model.id == token else { return }
                        if reader.problem == .bookmark && reader.canRetry {
                            reader.retry()
                        } else if reason == .remember {
                            reader.rememberAndBookmark(from: token)
                        } else {
                            model.retry(from: token)
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("bookmarks.retry")
                }
                if model.hasPendingWrites {
                    Button("Discard", role: .destructive) {
                        guard model.dismiss(token, discardFailedEdit: true) else { return }
                        // A file open or version change may still be waiting on this edit.
                        if reader.problem == .bookmark && reader.canRetry {
                            reader.retry()
                        } else if reader.problem == .retention || reader.problem == .bookmark {
                            reader.dismissProblem()
                        }
                    }
                    .accessibilityIdentifier("bookmarks.discard")
                }
            }
        case .loading, .idle: ProgressView("Loading bookmarks…")
        case .remembering: ProgressView("Remembering PDF…")
        case .saving: ProgressView("Saving bookmark…")
        case .removing: ProgressView("Removing bookmark…")
        case .locating: ProgressView("Finding passage…")
        }
    }

    private func problem(_ reason: WindowBookmarks.Failure) -> LocalizedStringKey {
        switch reason {
        case .remember: "Unbound couldn’t remember this PDF. Check file access and available storage."
        case .save: "The bookmark couldn’t be saved. Check available storage and try again."
        case .remove: "The bookmark couldn’t be removed. Check available storage and try again."
        case .load: "Unbound couldn’t load your bookmarks. Try opening the list again."
        case .locate: "Unbound couldn’t open this passage. Reload the list and choose a bookmark."
        case .restricted: "Bookmarks are unavailable for this version. Reopen the PDF to check access."
        case .stale: "This list is out of date. Reload it to see the latest bookmarks."
        }
    }

    // Numbers identify bookmarks, not the order of PDF revisions. Keep them
    // for this panel even when a removal or a reload changes the row indices.
    private func numberRepeatedLocations() {
        var seen: [SourcePosition: UUID] = [:]
        for entry in model.entries where !entry.isCurrentVersion {
            guard let point = entry.position, let previous = seen.updateValue(entry.id, forKey: point)
            else { continue }
            for id in [previous, entry.id] where bookmarkNumbers[id] == nil {
                bookmarkNumbers[id] = bookmarkNumbers.count + 1
            }
        }
    }

    private func version(_ entry: PersonalBookmark) -> String {
        if entry.isCurrentVersion { return String(localized: "Current version") }
        if let number = bookmarkNumbers[entry.id] {
            return String(localized: "Other version · Bookmark \(number)")
        }
        return String(localized: "Other version")
    }

    private func location(_ entry: PersonalBookmark) -> String {
        guard let point = entry.position, let date = entry.savedAt else { return "" }
        let time = date.formatted(date: .abbreviated, time: .shortened)
        return String(
            localized: "Page \(point.page + 1) · Position \(point.offset + 1) · \(version(entry)) · \(time)")
    }

    private var bookmarks: some View {
        List(selection: $selection) {
            ForEach(Array(model.entries.enumerated()), id: \.element.id) { index, entry in
                if let point = entry.position, let date = entry.savedAt {
                    HStack(spacing: 12) {
                        Button {
                            selection = entry.id
                            model.visit(entry, from: token)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Page \(point.page + 1) · Position \(point.offset + 1)").font(.headline)
                                Text(
                                    "\(version(entry)) · \(date.formatted(date: .abbreviated, time: .shortened))"
                                )
                                .font(.callout)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("bookmarks.visit.\(index)")
                        Button {
                            selection = entry.id
                            model.requestRemoval(entry, from: token)
                        } label: {
                            Label("Remove bookmark at \(location(entry))…", systemImage: "trash")
                        }
                        .labelStyle(.iconOnly)
                        .help("Remove Bookmark…")
                        .accessibilityIdentifier("bookmarks.remove.\(index)")
                    }
                    .padding(.vertical, 8)
                    .tag(entry.id)
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .frame(maxWidth: 580)
        .focused($listFocus)
        .task {
            // Let the new table join the window before taking focus back from Cancel.
            await Task.yield()
            guard !Task.isCancelled, model.id == token, model.state == .ready else { return }
            listFocus = true
        }
        .onKeyPress(.return) {
            guard let entry = model.entries.first(where: { $0.id == selection }) else { return .ignored }
            model.visit(entry, from: token)
            return .handled
        }
        .onDeleteCommand {
            if let entry = model.entries.first(where: { $0.id == selection }) {
                model.requestRemoval(entry, from: token)
            }
        }
    }
}

struct BookmarkFeedback: View {
    let model: WindowBookmarks
    let token: UUID

    var body: some View {
        let message = String(localized: "Bookmark saved")
        Label(message, systemImage: "bookmark.fill")
            .font(.headline)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.background, in: .capsule)
            .overlay { Capsule().strokeBorder(.primary.opacity(0.5)) }
            .padding(.bottom, 16)
            .allowsHitTesting(false)
            .accessibilityIdentifier("bookmarks.feedback")
            .task(id: token) {
                guard model.feedback == token else { return }
                AccessibilityNotification.Announcement(message).post()
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                model.clearFeedback(token)
            }
    }
}
