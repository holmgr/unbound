import SwiftUI
import UnboundCore
import UnboundRendering

/// Resolve status and descriptive text from a single visible inspection.
/// The library and the welcome window must agree about the default revision.
@MainActor
struct SavedPDF {
    let document: RecentDocument
    let download: LibraryDownload
    let needsLocation: Bool
    let publisherRecovery: Bool

    var name: String { document.displayName }

    var help: String {
        guard let host = document.host, host != name else { return name }
        return name + "\n" + host
    }

    var title: String {
        if case .file = document, name.count > 4, name.lowercased().hasSuffix(".pdf") {
            return String(name.dropLast(4))
        }
        return name
    }

    var source: String {
        if case .file = document { return String(localized: "On This Mac") }
        guard let host = document.host, host != name else { return String(localized: "Linked PDF") }
        return host
    }

    private var savedPosition: SavedPosition? {
        if case .link(let entry) = document { return entry.position(verifiedBy: item) }
        return document.position
    }

    var section: String? {
        guard let section = savedPosition?.section,
            section.localizedCaseInsensitiveCompare(title) != .orderedSame,
            section.localizedCaseInsensitiveCompare(name) != .orderedSame
        else { return nil }
        return section
    }

    var date: String? {
        let read = document.lastRead
        if read == .distantPast { return nil }
        let calendar = Calendar.current
        if calendar.isDateInToday(read) { return String(localized: "Today") }
        if calendar.isDateInYesterday(read) { return String(localized: "Yesterday") }
        if calendar.isDate(read, equalTo: .now, toGranularity: .year) {
            return read.formatted(.dateTime.month(.abbreviated).day())
        }
        return read.formatted(date: .abbreviated, time: .omitted)
    }

    var preview: LibraryPreview? {
        guard download.inspection == document.inspection, !needsLocation else { return nil }
        return download.preview
    }

    private var item: UnboundCore.LibraryItem? {
        download.inspection == document.inspection ? download.item : nil
    }

    var position: String? {
        guard let page = savedPosition?.page else { return nil }
        if let total = preview?.pageCount, total >= page {
            return String(localized: "Page \(page) of \(total)")
        }
        return String(localized: "Page \(page)")
    }

    var page: String? {
        savedPosition.map { String(localized: "Page \($0.page)") }
    }

    var progress: Double? {
        guard let page = savedPosition?.page, let total = preview?.pageCount,
            page <= total, total > 1
        else { return nil }
        return Double(page) / Double(total)
    }

    var update: String? {
        guard case .link(let entry) = document else { return nil }
        if entry.hasOnlineUpdate { return String(localized: "Online-only update") }
        if entry.hasUpdate { return String(localized: "Update available") }
        return nil
    }

    var savedUpdate: Bool { update != nil && item?.canPin == true }

    var managesRecovery: Bool { publisherRecovery && item?.canPin != true }

    var publisherAction: String? {
        if managesRecovery { return String(localized: "Manage…") }
        switch item?.reuse {
        case .connectionRequired: return String(localized: "Reconnect…")
        case .onlineOnly: return String(localized: "Open Online…")
        default: return nil
        }
    }

    struct Availability {
        var title: String
        var icon: String
        var color: Color
        var detail: String?
        var checkFailed = false
        var checking = false
    }

    var availability: Availability {
        var status = copyAvailability
        status.checking = item?.isCheckingPublisher == true && update == nil
        return status
    }

    private var copyAvailability: Availability {
        if needsLocation {
            return Availability(
                title: String(localized: "Locate PDF…"), icon: "folder", color: .libraryAction)
        }
        if case .file = document {
            return Availability(title: source, icon: "desktopcomputer", color: .librarySecondary)
        }
        guard let item else {
            if download.inspection == document.inspection && download.failed {
                return Availability(
                    title: String(localized: "Can’t verify saved copy"),
                    icon: "exclamationmark.triangle", color: .libraryWarning)
            }
            return Availability(
                title: String(localized: "Checking saved copy…"), icon: "clock",
                color: .librarySecondary)
        }
        let summary = OfflineSummary(item)
        switch item.reuse {
        case .offline where !item.isFresh || item.lastFailure != nil:
            let date = item.verifiedAt.formatted(date: .numeric, time: .shortened)
            return Availability(
                title: item.isPinned
                    ? String(localized: "Pinned offline") : String(localized: "Offline copy"),
                icon: summary.icon,
                color: .libraryOffline, detail: String(localized: "Verified \(date)"),
                checkFailed: item.lastFailure != nil && update == nil)
        case .offline:
            return Availability(title: summary.title, icon: summary.icon, color: .libraryOffline)
        case .offlineUntil(let deadline):
            let time = deadline.formatted(date: .numeric, time: .standard)
            return Availability(
                title: item.isPinned
                    ? String(localized: "Pinned offline until") : String(localized: "Offline until"),
                icon: summary.icon, color: .libraryOffline, detail: time,
                checkFailed: item.lastFailure != nil && update == nil)
        case .connectionRequired, .onlineOnly:
            return Availability(
                title: summary.title, icon: item.pinRequested ? "pin.slash" : summary.icon,
                color: .libraryWarning, detail: item.pinRequested ? String(localized: "Pin paused") : nil)
        }
    }

    var details: String {
        var parts = [source, position, section]
        let status = availability
        if case .link(let entry) = document {
            guard let checked = entry.lastChecked, let updates = entry.updates else { return "" }
            let when = checked.formatted(date: .numeric, time: .shortened)
            let schedule =
                updates == .automatic
                ? String(localized: "Automatic checks") : String(localized: "Manual checks")
            parts += [status.title, status.detail, update, String(localized: "Checked \(when)"), schedule]
            if item?.isCheckingPublisher == true {
                parts.append(String(localized: "Checking for changes"))
            } else if let failure = item?.lastFailure {
                parts.append(String(localized: "Last check failed, \(failure.summary)"))
            }
        } else if needsLocation {
            parts.append(status.title)
        }
        if let date { parts.append(String(localized: "Last read \(date)")) }
        return parts.compactMap { $0 }.joined(separator: ", ")
    }
}

extension Color {
    // The text accents contrast with both the window surface and a tinted selection.
    static let libraryAction = libraryInk(0x513AB2, 0xC5BAFF)
    static let libraryButton = libraryInk(0x5C45BD, 0x7560DB)
    static let libraryOffline = libraryInk(0x126454, 0x82DDC5)
    static let libraryWarning = libraryInk(0x874400, 0xFFC27D)
    static let librarySecondary = libraryInk(0x535360, 0xC1C1CC)
    static let libraryFill = libraryInk(0x5944BD, 0xAD9AFF)

    private static func libraryInk(_ light: Int, _ dark: Int) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
                return NSColor(
                    srgbRed: CGFloat(value >> 16) / 255,
                    green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
            })
    }
}

/// A covered welcome view or recycled table cell must release its inspection.
struct VisiblePDF<Content: View>: View {
    let reader: ReaderWindow
    let document: RecentDocument
    let visible: Bool
    @ViewBuilder let content: (SavedPDF) -> Content
    @State private var download = LibraryDownload()
    @State private var clock = UUID()

    private struct Request: Equatable {
        let inspection: UUID?
        let clock: UUID
    }

    var body: some View {
        let request = Request(inspection: visible ? document.inspection : nil, clock: clock)
        content(
            SavedPDF(
                document: document, download: download,
                needsLocation: reader.relinkTarget == document.id && reader.problem != nil,
                publisherRecovery: reader.libraryID == nil && reader.publisherRecoveryDocument == document.id)
        )
        .task(id: request) {
            guard !Task.isCancelled else { return }
            if request.inspection != nil {
                await download.inspectVisible(document, in: reader.library)
            } else {
                download.clearReading()
            }
        }
        .onDisappear { download.clearReading() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) {
            _ in recheck()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)) { _ in recheck() }
    }

    private func recheck() {
        guard visible, case .link = document else { return }
        download.clearReading()
        clock = UUID()
    }
}
