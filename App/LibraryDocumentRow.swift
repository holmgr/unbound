import SwiftUI
import UnboundCore
import UnboundRendering

extension ReaderWindow {
    func activateLibraryDocument(_ document: RecentDocument, from token: UUID) {
        if relinkTarget == document.id, problem != nil {
            guard browse(.select(document.id), from: token), dismissLibrary(token) else { return }
            choosePDF(relinking: document.id)
        } else {
            openDocument(document, from: token)
        }
    }
}

struct LibraryDocumentRow: View {
    let reader: ReaderWindow
    let token: UUID
    let document: RecentDocument
    let compact: Bool
    let viewport: CGRect
    // AppKit mounts list cells in separate hosts. Pass the window override through.
    let contrast: ColorSchemeContrast
    let focus: FocusState<LibraryPanel.Focus?>.Binding
    let selected: Bool
    @State private var hovered = false
    @State private var visible = false

    // Keep the existing per-source identifiers independent of search and sort.
    private var index: Int {
        let library = reader.library
        switch document {
        case .file: return library.localItems.firstIndex { $0.id == document.id } ?? 0
        case .link(let entry):
            let links = entry.pinRequested ? library.pinnedLinks : library.otherLinks
            return links.firstIndex { $0.id == document.id } ?? 0
        }
    }

    private var identifier: String {
        switch document {
        case .file: "library.open.\(index)"
        case .link(let entry): entry.pinRequested ? "library.pinned.\(index)" : "library.link.\(index)"
        }
    }

    var body: some View {
        VisiblePDF(reader: reader, document: document, visible: visible) { pdf in
            HStack(spacing: compact ? 7 : 12) {
                Button {
                    reader.activateLibraryDocument(document, from: token)
                } label: {
                    SavedPDFRow(pdf: pdf, compact: compact, contrast: contrast)
                        .frame(maxWidth: .infinity, minHeight: compact ? 60 : 72)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .documentHelp(pdf.help)
                .accessibilityLabel(Text(verbatim: pdf.name))
                .accessibilityValue(actionDescription(pdf))
                .accessibilityIdentifier(identifier)
                actions(pdf)
                    .focusable(selected, interactions: .edit)
                    .focused(focus, equals: .action(document.id))
                    .focusEffectDisabled()
                    .overlay {
                        if focus.wrappedValue == .action(document.id) {
                            RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(Color.libraryAction, lineWidth: 2)
                                .allowsHitTesting(false)
                        }
                    }
                    .onKeyPress(keys: [.space, .return]) { key in
                        guard key.modifiers.isEmpty else { return .ignored }
                        manage()
                        return .handled
                    }
            }
            .background(.primary.opacity(hovered ? 0.055 : 0), in: .rect(cornerRadius: 8))
            .onHover { hovered = $0 }
            .accessibilityElement(children: .contain)
            .overlay(alignment: .bottom) {
                Divider()
            }
        }
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.frame(in: .global).intersects(viewport)
        } action: {
            visible = $0
        }
    }

    private func actionDescription(_ pdf: SavedPDF) -> Text {
        if let action = pdf.publisherAction { return Text("\(action), \(pdf.details)") }
        if pdf.savedUpdate { return Text("Opens saved copy, \(pdf.details)") }
        return Text(verbatim: pdf.details)
    }

    private func manage() {
        guard reader.browse(.select(document.id), from: token) else { return }
        switch document {
        case .file(let saved):
            // Return from the confirmation sheet to the document.
            focus.wrappedValue = .list
            reader.requestRemoval(saved.id)
        case .link(let entry): reader.manageLink(entry, from: token)
        }
    }

    @ViewBuilder private func actions(_ pdf: SavedPDF) -> some View {
        switch document {
        case .file:
            Button(action: manage) {
                actionIcon("minus.circle")
            }
            .accessibilityLabel(Text("Forget \(pdf.name)…"))
            .accessibilityIdentifier("library.forget.\(index)")
            .help("Forget This PDF…")
            .buttonStyle(.plain)
        case .link(let entry):
            Button(action: manage) {
                actionIcon("ellipsis.circle")
            }
            .accessibilityLabel(Text("Manage \(pdf.name)…"))
            .accessibilityValue(Text(verbatim: entry.host ?? ""))
            .accessibilityIdentifier(identifier + ".manage")
            .help("Manage Linked PDF…")
            .buttonStyle(.plain)
        }
    }

    private func actionIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 15))
            .frame(width: 27, height: 30)
            .foregroundStyle(contrast == .increased ? .primary : Color.librarySecondary)
            .contentShape(Rectangle())
    }
}
