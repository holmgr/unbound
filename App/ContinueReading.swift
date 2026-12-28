import SwiftUI
import UnboundRendering

struct ContinueReading: View {
    let reader: ReaderWindow
    let featured: RecentDocument
    let others: [RecentDocument]
    let visible: Bool

    @Environment(\.usesWindowToolbar) private var toolbar
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered: UUID?

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 700 && proxy.size.height >= 585
            let short = proxy.size.height < 380
            let height = max(0, proxy.size.height)
            let rowHeight = wide ? min(78, height * 0.108) : min(54, max(39, height * 0.14))
            let width = wide ? min(760, max(656, proxy.size.width * 0.79)) : 610
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("Continue Reading")
                        .font(.system(size: wide ? 32 : short ? 21 : 23, weight: .bold, design: .serif))
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("resume.title")
                    Spacer(minLength: 0)
                    if !toolbar {
                        HStack(spacing: wide ? 18 : 12) { OpenPDFControls(reader: reader) }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.primary)
                            .font(wide ? .body : .callout)
                            .fixedSize()
                    }
                }
                .padding(.bottom, wide ? 24 : short ? 8 : 13)
                VisiblePDF(reader: reader, document: featured, visible: visible) { pdf in
                    if short {
                        shallowFeature(pdf)
                    } else {
                        feature(pdf, wide: wide, height: wide ? min(height * 0.327, 246) : 126)
                    }
                }
                .padding(.bottom, wide ? 28 : short ? 7 : 12)
                recentHeading(wide: wide)
                    .padding(.bottom, wide ? 8 : 2)
                if !others.isEmpty {
                    Divider()
                    ForEach(Array(others.enumerated()), id: \.element.id) { index, document in
                        VisiblePDF(reader: reader, document: document, visible: visible) { pdf in
                            action(pdf, index: index + 1) {
                                SavedPDFRow(pdf: pdf, compact: !wide, recent: true, contrast: contrast)
                                    .frame(height: rowHeight)
                                    .contentShape(Rectangle())
                                    .background {
                                        RoundedRectangle(cornerRadius: 7)
                                            .fill(.primary.opacity(hovered == document.id ? 0.055 : 0))
                                            .padding(.horizontal, -7)
                                    }
                            }
                            .buttonStyle(.plain)
                            .onHover { inside in
                                if inside {
                                    hovered = document.id
                                } else if hovered == document.id {
                                    hovered = nil
                                }
                            }
                        }
                        Divider()
                    }
                }
                if height > (wide ? 640 : 478) {
                    Text("Drop a PDF here or paste a link with ⌘V")
                        .font(.body)
                        .foregroundStyle(secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, wide ? 26 : 20)
                        .accessibilityIdentifier("resume.drop")
                }
            }
            .frame(maxWidth: width)
            .padding(.horizontal, wide ? 22 : 18)
            .frame(width: proxy.size.width, height: height)
        }
    }

    private var secondary: Color { contrast == .increased ? .primary : .librarySecondary }

    private func recentHeading(wide: Bool) -> some View {
        HStack {
            if !others.isEmpty {
                Text("Recent PDFs")
                    .font(.system(size: wide ? 21 : 17, weight: .bold, design: .serif))
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            Button(action: reader.showLibrary) {
                HStack(spacing: 6) {
                    Text("View Library")
                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .font(.body.weight(.medium))
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(contrast == .increased ? .primary : Color.libraryAction)
            .help("Show Library (⌥⌘L)")
            .accessibilityLabel("View Library")
            .accessibilityIdentifier("resume.all")
        }
    }

    private func feature(_ pdf: SavedPDF, wide: Bool, height: CGFloat) -> some View {
        HStack(spacing: wide ? 34 : 18) {
            PDFCover(pdf: pdf, width: height * 0.69, height: height)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: wide ? 6 : 3) {
                    Text(verbatim: pdf.title)
                        .font(.system(size: wide ? 28 : 20, weight: .bold, design: .serif))
                        .lineLimit(wide ? 2 : 1)
                        .truncationMode(.middle)
                    if wide {
                        if let section = pdf.section {
                            Text(verbatim: section)
                                .font(.system(size: 16, weight: .medium))
                                .lineLimit(1)
                        }
                        Text(verbatim: pdf.source)
                            .font(.system(size: 14))
                            .foregroundStyle(secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        HStack(spacing: 6) {
                            if let section = pdf.section {
                                Text(verbatim: section)
                                Text("·")
                            }
                            Text(verbatim: pdf.source)
                                .truncationMode(.middle)
                                .layoutPriority(1)
                        }
                        .font(.body)
                        .foregroundStyle(secondary)
                        .lineLimit(1)
                    }
                }
                .accessibilityHidden(true)
                .padding(.bottom, wide ? 20 : 8)
                if pdf.position != nil || pdf.document.host != nil || pdf.needsLocation {
                    HStack(spacing: 6) {
                        if let position = pdf.position {
                            Text(verbatim: position)
                                .font(.system(size: wide ? 14 : 12, weight: .medium))
                                .foregroundStyle(secondary)
                                .lineLimit(1)
                        }
                        if pdf.document.host != nil || pdf.needsLocation {
                            if pdf.position != nil { Spacer(minLength: 0) }
                            AvailabilityLabel(status: pdf.availability, compact: !wide, contrast: contrast)
                        }
                    }
                    .accessibilityHidden(true)
                    if let progress = pdf.progress {
                        ReadingLine(progress: progress)
                            .padding(.top, wide ? 8 : 5)
                    }
                }
                HStack(spacing: wide ? 16 : 9) {
                    resume(pdf, large: wide)
                    if let update = pdf.update {
                        Label(update, systemImage: "arrow.triangle.2.circlepath")
                            .font(wide ? .body.weight(.medium) : .callout.weight(.medium))
                            .foregroundStyle(Color.libraryAction)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.top, wide ? 22 : 10)
            }
            .frame(maxWidth: wide ? 380 : .infinity, alignment: .leading)
            if wide { Spacer(minLength: 0) }
        }
        .frame(minHeight: height)
    }

    private func shallowFeature(_ pdf: SavedPDF) -> some View {
        HStack(spacing: 13) {
            PDFCover(pdf: pdf, width: 44, height: 66)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: pdf.name)
                    .font(.system(size: 15, weight: .semibold))
                HStack(spacing: 5) {
                    Text(verbatim: pdf.source)
                    if let page = pdf.page {
                        Text("·")
                        Text(verbatim: page).fixedSize()
                    }
                }
                .font(.callout)
                .foregroundStyle(secondary)
                if pdf.document.host != nil {
                    HStack(spacing: 6) {
                        AvailabilityLabel(status: pdf.availability, compact: true, contrast: contrast)
                        if let update = pdf.update {
                            Text(verbatim: update)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(Color.libraryAction)
                        }
                    }
                }
            }
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHidden(true)
            resume(pdf, large: false)
        }
    }

    @ViewBuilder private func resume(_ pdf: SavedPDF, large: Bool) -> some View {
        if pdf.managesRecovery {
            action(pdf, index: 0) {
                Label("Manage…", systemImage: "ellipsis.circle")
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(contrast == .increased ? .primary : Color.libraryAction)
            .fixedSize()
        } else {
            action(pdf, index: 0) {
                Label {
                    if pdf.needsLocation {
                        Text("Locate PDF…")
                    } else if let action = pdf.publisherAction {
                        Text(verbatim: action)
                    } else if pdf.savedUpdate {
                        Text("Resume saved copy")
                    } else {
                        Text("Resume")
                    }
                } icon: {
                    Image(
                        systemName: pdf.needsLocation
                            ? "folder" : pdf.publisherAction != nil ? "globe" : "book")
                }
                .font(.system(size: large ? 14 : 13, weight: .semibold))
                .padding(.horizontal, large ? 17 : 13)
                .frame(minHeight: large ? 37 : 31)
            }
            .buttonStyle(ResumeStyle())
            .fixedSize()
        }
    }

    @ViewBuilder private func action<Label: View>(
        _ pdf: SavedPDF, index: Int, @ViewBuilder label: () -> Label
    ) -> some View {
        let button = Button {
            guard visible, reader.libraryID == nil else { return }
            if pdf.managesRecovery, case .link(let entry) = pdf.document {
                reader.manageRecovery(entry)
            } else if pdf.needsLocation && reader.relinkTarget == pdf.document.id {
                reader.choosePDF(relinking: pdf.document.id)
            } else {
                reader.openDocument(pdf.document)
            }
        } label: {
            label()
        }
        .documentHelp(pdf.name)
        .accessibilityLabel(Text(verbatim: pdf.name))
        .accessibilityValue(actionDescription(pdf, featured: index == 0))
        switch pdf.document {
        case .file(let file):
            button
                .accessibilityIdentifier("resume.file.\(index)")
                .contextMenu {
                    Button("Forget This PDF…", role: .destructive) { forget(file.id) }
                }
                .accessibilityAction(named: Text("Forget This PDF…")) { forget(file.id) }
        case .link:
            button.accessibilityIdentifier("resume.link.\(index)")
        }
    }

    private func actionDescription(_ pdf: SavedPDF, featured: Bool) -> Text {
        if let action = pdf.publisherAction { return Text("\(action), \(pdf.details)") }
        if pdf.savedUpdate { return Text("Resume saved copy, \(pdf.details)") }
        if featured && !pdf.needsLocation { return Text("Resume, \(pdf.details)") }
        return Text(verbatim: pdf.details)
    }

    private func forget(_ id: UUID) {
        guard visible, reader.libraryID == nil else { return }
        reader.requestRemoval(id)
    }
}

struct ResumeStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        configuration.label
            .foregroundStyle(.white)
            .background(Color(red: 0.36, green: 0.27, blue: 0.74), in: shape)
            .overlay { shape.fill(.black.opacity(configuration.isPressed ? 0.2 : 0)) }
            .overlay {
                if contrast == .increased { shape.strokeBorder(.primary, lineWidth: 1) }
            }
            .opacity(enabled ? 1 : 0.65)
            .contentShape(shape)
    }
}
