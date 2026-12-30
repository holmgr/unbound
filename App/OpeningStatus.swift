import SwiftUI
import UnboundCore
import UnboundRendering

struct TransferSummary {
    let title: String
    let fraction: Double?
    let amount: String?

    init(_ progress: TransferProgress) {
        switch progress {
        case .connecting:
            title = String(localized: "Connecting")
            fraction = nil
            amount = nil
        case .receiving(let bytes, let total):
            title = String(localized: "Downloading PDF")
            let received = Int64(bytes).formatted(.byteCount(style: .file, spellsOutZero: false))
            if let total, total > 0 {
                let ratio = min(1, max(0, Double(bytes) / Double(total)))
                fraction = ratio
                // Do not round a partial transfer up to completion.
                let percent = ratio.formatted(.percent.precision(.fractionLength(0)).rounded(rule: .down))
                let expected = Int64(total).formatted(.byteCount(style: .file, spellsOutZero: false))
                amount = String(localized: "\(received) of \(expected) · \(percent)")
            } else {
                fraction = nil
                amount = received
            }
        case .verifying:
            title = String(localized: "Checking PDF")
            fraction = nil
            amount = nil
        }
    }
}

/// In an inactive light window AppKit's gray fill and track can fall
/// below 3:1. Keep quantitative progress legible before activation too.
private struct TransferBar: ProgressViewStyle {
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if let fraction = configuration.fractionCompleted {
            GeometryReader { area in
                Capsule()
                    .fill(.primary.opacity(contrast == .increased ? 0.06 : 0.12))
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(.primary.opacity(contrast == .increased ? 1 : 0.76))
                            .frame(width: area.size.width * fraction)
                    }
            }
            .frame(height: 5)
        } else {
            ProgressView(configuration).progressViewStyle(.linear)
        }
    }
}

struct OpeningStatus: View {
    let host: String?
    let transfer: TransferProgress?
    let cancel: () -> Void
    private var reader: ReaderWindow?
    @Environment(\.colorSchemeContrast) private var contrast

    init(host: String?, transfer: TransferProgress?, cancel: @escaping () -> Void) {
        self.host = host
        self.transfer = transfer
        self.cancel = cancel
    }

    init(reader: ReaderWindow, cancel: @escaping () -> Void) {
        self.init(host: reader.openingHost, transfer: reader.transfer, cancel: cancel)
        self.reader = reader
    }

    var body: some View {
        HStack(spacing: 14) {
            if let transfer {
                download(TransferSummary(transfer))
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("Opening PDF")
                Text("Opening PDF…")
                Spacer(minLength: 0)
            }
            Button("Cancel", role: .cancel, action: cancel)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("open.cancel")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private func download(_ summary: TransferSummary) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(verbatim: summary.title).fontWeight(.medium)
                    .accessibilityHidden(true)
                    .layoutPriority(1)
                if let host {
                    Text(verbatim: host)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(Color.primary.opacity(contrast == .increased ? 1 : 0.8))
                        .statusAccessibility("open.host", in: reader, publisher: host) {
                            [decision = reader?.openingDecisionID] window in
                            guard window.openingDecisionID == decision, window.transfer != nil else {
                                return nil
                            }
                            return window.openingHost
                        }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                ProgressView(value: summary.fraction)
                    .progressViewStyle(TransferBar())
                    .controlSize(.small)
                    .frame(minWidth: 48)
                    .accessibilityLabel(Text(verbatim: summary.title))
                    .accessibilityIdentifier("open.progress")
                if let amount = summary.amount {
                    Text(verbatim: amount)
                        .font(.callout.monospacedDigit())
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                        .accessibilityLabel("Downloaded")
                        .accessibilityValue(Text(verbatim: amount))
                        .accessibilityIdentifier("open.received")
                }
            }
        }
    }
}
