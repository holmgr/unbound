import SwiftUI
import UnboundCore
import UnboundRendering

struct FileUpdateBar: View {
    let reader: ReaderWindow

    var body: some View {
        let changes = reader.changes
        let actions = reader.localUpdateActions
        if changes.notice == .later && !reader.isOpening && reader.problem == nil {
            Divider()
            HStack {
                Spacer()
                Button("View Update") { if reader.canViewUpdate { actions.accept() } }
                    .disabled(!reader.canViewUpdate)
                    .help("View the updated PDF (⇧⌘R)")
                    .accessibilityIdentifier("change.deferred")
            }
            .id(actions.decisionID)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        } else if changes.showsNotice && !reader.isOpening && reader.problem == nil {
            Divider()
            Group {
                switch changes.notice {
                case .available:
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.triangle.2.circlepath").accessibilityHidden(true)
                        Text("An updated PDF is available.")
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("change.notice")
                        Spacer(minLength: 0)
                        later(actions)
                        Button("View Update") { actions.accept() }
                            .disabled(reader.isRemembering)
                            .help("Switch this window to the updated PDF")
                            .accessibilityIdentifier("change.view")
                    }
                    .id(actions.decisionID)
                case .choose(let match):
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Text(match.explanation)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("change.explanation")
                            Spacer(minLength: 0)
                            later(actions)
                        }
                        PassageButtons(match: match) { actions.accept($0) }
                            .disabled(reader.isRemembering)
                    }
                    .id(actions.decisionID)
                case .moved, .removed, .unavailable:
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                        Text(problem)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("change.problem")
                        Spacer(minLength: 0)
                        if let document = reader.relinkTarget {
                            Button("Locate PDF…") { reader.choosePDF(relinking: document) }
                                .accessibilityIdentifier("change.locate")
                        } else if changes.notice == .unavailable && changes.isMonitoring {
                            Button("Try Again") { changes.check() }
                                .disabled(changes.isChecking)
                                .accessibilityIdentifier("change.retry")
                        } else {
                            Button("Open PDF…", action: reader.choosePDF)
                                .accessibilityIdentifier("change.open")
                        }
                        Button {
                            changes.dismissNotice()
                        } label: {
                            Label("Dismiss", systemImage: "xmark")
                        }
                        .buttonStyle(.borderless)
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("change.dismiss")
                    }
                case .none, .later: EmptyView()
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.primary.opacity(0.035))
        }
    }

    private func later(_ actions: ReaderWindow.LocalUpdateActions) -> some View {
        Button("Later", action: actions.later)
            .help("Keep this version open. Choose View Update in the File menu to switch later.")
            .accessibilityIdentifier("change.later")
    }

    private var problem: LocalizedStringKey {
        switch reader.changes.notice {
        case .removed: "The original file is missing. You can keep reading this copy until you close it."
        case .moved: "The PDF moved. Choose it again to follow future changes."
        default: "The changed PDF couldn’t be read. You can keep reading this copy."
        }
    }
}

extension PassageMatch {
    var explanation: LocalizedStringKey {
        switch self {
        case .ambiguous(let points) where points.count == 1:
            "Unbound found a possible match. Where would you like to continue?"
        case .ambiguous:
            "Unbound found multiple possible matches. Where would you like to continue?"
        case .missing(nil):
            "Unbound couldn’t match your passage. Start at the beginning or keep reading this version."
        case .missing(.some):
            "Unbound couldn’t match your passage. Try the suggested section or start at the beginning."
        case .exact: "Continue at the matching passage."
        }
    }
}

struct PassageButtons: View {
    let match: PassageMatch
    let choose: (RevisionResolution) -> Void

    var body: some View {
        HStack(spacing: 8) {
            switch match {
            case .ambiguous(let points):
                if points.count <= 2 && Set(points.map(\.page)).count == points.count {
                    matches(points)
                } else {
                    Menu("Choose a Match") { matches(points) }
                        .fixedSize()
                        .accessibilityIdentifier("change.choices")
                }
            case .missing(let section):
                if let section {
                    Button("Section on Page \(section.page+1)") { choose(.match(section)) }
                        .accessibilityIdentifier("change.section")
                }
            case .exact:
                Button("Continue") { choose(.automatic) }
                    .accessibilityIdentifier("change.continue")
            }
            Button("Start at Beginning") { choose(.beginning) }
                .accessibilityIdentifier("change.beginning")
        }
    }

    private func matches(_ points: [SourcePosition]) -> some View {
        ForEach(Array(points.enumerated()), id: \.offset) { index, point in
            let repeated = points.contains { $0.page == point.page && $0 != point }
            Button {
                choose(.match(point))
            } label: {
                if repeated {
                    Text("Page \(point.page+1), match \(index+1)")
                } else {
                    Text("Page \(point.page+1)")
                }
            }
            .accessibilityIdentifier("change.match.\(index)")
        }
    }
}
