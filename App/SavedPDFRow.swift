import SwiftUI
import UnboundRendering

struct PDFCover: View {
    let pdf: SavedPDF
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        Group {
            if let image = pdf.preview?.image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .overlay { Rectangle().strokeBorder(.primary.opacity(0.15), lineWidth: 0.6) }
                    .shadow(color: .black.opacity(0.16), radius: height > 80 ? 4 : 1, y: height > 80 ? 2 : 1)
            } else {
                Image(systemName: pdf.needsLocation ? "doc.badge.ellipsis" : "doc.text")
                    .font(.system(size: min(width * 0.69, height * 0.56), weight: .light))
                    .foregroundStyle(Color.librarySecondary)
            }
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}

struct ReadingLine: View {
    let progress: Double

    var body: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(.primary.opacity(0.13))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Color.libraryFill)
                        .frame(width: max(2, proxy.size.width * progress))
                }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

struct AvailabilityLabel: View {
    let status: SavedPDF.Availability
    var compact = false
    var update: String?
    var action: String?
    let contrast: ColorSchemeContrast

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 1 : 3) {
            HStack(spacing: 5) {
                Image(systemName: status.icon)
                    .font(.system(size: compact ? 11 : 12, weight: .medium))
                    .accessibilityHidden(true)
                Text(verbatim: status.title)
                    .font(.system(size: compact ? 12 : 13, weight: .medium))
            }
            .foregroundStyle(contrast == .increased ? .primary : status.color)
            if status.detail != nil || action != nil {
                HStack(spacing: 4) {
                    if let detail = status.detail {
                        Text(verbatim: detail)
                        if action != nil { Text("·") }
                    }
                    if let action {
                        Text(verbatim: action)
                            .fontWeight(.medium)
                            .foregroundStyle(contrast == .increased ? .primary : Color.libraryAction)
                    }
                }
                .font(.system(size: compact ? 11 : 12))
                .foregroundStyle(contrast == .increased ? .primary : Color.librarySecondary)
            }
            if status.checking {
                Label("Checking for changes", systemImage: "arrow.clockwise")
                    .font(.system(size: compact ? 11 : 12, weight: .medium))
                    .foregroundStyle(contrast == .increased ? .primary : Color.librarySecondary)
            } else if status.checkFailed {
                Label("Last check failed", systemImage: "exclamationmark.triangle")
                    .font(.system(size: compact ? 11 : 12, weight: .medium))
                    .foregroundStyle(contrast == .increased ? .primary : Color.libraryWarning)
            }
            if let update {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .accessibilityHidden(true)
                    Text(verbatim: update)
                }
                .font(.system(size: compact ? 11 : 12, weight: .medium))
                .foregroundStyle(contrast == .increased ? .primary : Color.libraryAction)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.9)
    }
}

struct SavedPDFRow: View {
    let pdf: SavedPDF
    let compact: Bool
    var recent = false
    let contrast: ColorSchemeContrast

    var body: some View {
        HStack(spacing: compact ? 11 : 16) {
            PDFCover(pdf: pdf, width: compact ? 34 : 50, height: compact ? (recent ? 39 : 44) : 54)
            VStack(alignment: .leading, spacing: compact ? 2 : 5) {
                Text(verbatim: pdf.title)
                    .font(.system(size: compact ? 13 : 15, weight: .semibold))
                    .truncationMode(.middle)
                subtitle
                    .font(.system(size: compact ? 12 : 13))
                    .foregroundStyle(secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !compact {
                VStack(alignment: .leading, spacing: 6) {
                    if let position = pdf.position {
                        Text(verbatim: position)
                            .lineLimit(1)
                            .minimumScaleFactor(0.9)
                            .font(.system(size: 13))
                            .foregroundStyle(secondary)
                    }
                    if let progress = pdf.progress {
                        ReadingLine(progress: progress)
                            .frame(maxWidth: 102)
                    }
                }
                .frame(width: recent ? 136 : 112, alignment: .leading)
            }
            Group {
                if compact, case .file = pdf.document, !pdf.needsLocation {
                    if let date = pdf.date {
                        Text(verbatim: date)
                            .font(.system(size: 12))
                            .foregroundStyle(secondary)
                    }
                } else {
                    AvailabilityLabel(
                        status: pdf.availability, compact: compact, update: pdf.update,
                        action: pdf.publisherAction, contrast: contrast)
                }
            }
            .frame(width: compact ? nil : 160, alignment: compact ? .trailing : .leading)
            .frame(maxWidth: compact ? 144 : nil)
            .fixedSize(horizontal: compact, vertical: false)
            if recent {
                Image(systemName: "chevron.forward")
                    .font(.system(size: compact ? 11 : 13, weight: .medium))
                    .foregroundStyle(secondary)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }

    private var secondary: Color { contrast == .increased ? .primary : .librarySecondary }

    @ViewBuilder private var subtitle: some View {
        let source = Text(verbatim: pdf.source).truncationMode(.middle)
        if compact, let page = pdf.page {
            HStack(spacing: 5) {
                source
                Text("·")
                Text(verbatim: page).fixedSize()
            }
        } else if !compact, case .file = pdf.document {
            Text(verbatim: pdf.date ?? pdf.source)
        } else if !compact, !recent, let date = pdf.date {
            // A publisher may be the only distinction between two manuals.
            ViewThatFits(in: .horizontal) {
                Text(verbatim: pdf.source + " · " + date).fixedSize()
                source
            }
        } else {
            source
        }
    }
}
