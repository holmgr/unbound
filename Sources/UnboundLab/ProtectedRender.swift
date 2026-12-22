import AppKit
import CryptoKit
import PDFKit
import RenderComparison
import UnboundCore
import UnboundFixtures
import UnboundRendering

@MainActor
private final class FixtureSession: SessionAuthenticating {
    func authenticate() async throws -> SymmetricKey { SymmetricKey(size: .bits256) }
    func cancel() {}
}

extension Experiment {
    static func readMarker() throws -> UUID {
        guard let input = readLine(), let marker = UUID(uuidString: input) else { throw TrialError.setup }
        return marker
    }

    nonisolated static func inspect(marker: UUID) async throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        guard home.path.hasSuffix("/Containers/com.holmgr.Unbound.RenderLab/Data") else {
            throw TrialError.scope
        }
        var roots = [home]
        if !temporary.path.hasPrefix(home.path + "/") {
            guard temporary.path.hasSuffix("/T/com.holmgr.Unbound.RenderLab") else { throw TrialError.scope }
            roots.append(temporary)
        }
        let check = MarkerCheck(marker)
        for root in roots {
            let detected: Bool
            do { detected = try check.detectsFiles(in: root) } catch { throw TrialError.inspection }
            if detected { throw TrialError.leak }
        }
    }

    static func protected(interrupt: Bool) async throws {
        let marker = try readMarker()
        let owner = WindowSession(scope: .protected, authenticator: FixtureSession())
        let peer = WindowSession(scope: .protected, authenticator: FixtureSession())
        let ordinary = WindowSession(scope: .ordinary)
        let ordinaryBook = try await ordinary.open(OpenPDF(data: ReferenceManual.pdf(.original)))
        defer {
            peer.close()
            ordinary.close()
            owner.close()
        }
        try await owner.unlock()
        let grant = try owner.permit()
        let reading = try await owner.open(OpenPDF(data: ReferenceManual.pdf(.original, sentinel: marker)))
        let slice = try await owner.slice(pages: 0..<4, for: reading.revision)
        guard reading.summary.title == marker.uuidString,
            try owner.read(slice).text.contains(marker.uuidString),
            (try? peer.read(slice)) == nil, (try? ordinary.read(slice)) == nil
        else { throw TrialError.isolation }
        try await peer.unlock()
        let other = try await peer.open(OpenPDF(data: ReferenceManual.pdf(.inserted)))
        guard (try? peer.read(slice)) == nil else { throw TrialError.isolation }

        let host = window()
        defer { host.close() }
        let text = NativeReader(frame: bounds, owner: owner)
        let web = WebReaderTrial(frame: bounds, owner: owner)
        let original = OriginalReader(frame: bounds, owner: owner)
        for scheme in [Scheme.light, .dark] {
            host.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
            host.contentView = text
            try text.display(slice, scheme: scheme, increasedContrast: false)
            text.layoutSubtreeIfNeeded()
            guard let passageView = text.documentView as? NSTextView,
                passageView.string.contains(marker.uuidString), text.isUsingTextKit2,
                passageView.writablePasteboardTypes.isEmpty
            else { throw TrialError.native }
            try text.select(passage, length: 42)
            host.contentView = web
            try web.display(slice, scheme: scheme, increasedContrast: false)
            try await awaitWeb(web)
            guard try await web.find(marker.uuidString) else { throw TrialError.web }
            host.contentView = original
            try original.display(reading.revision, at: SourcePosition(page: 0, offset: 0), scheme: scheme)
            original.layoutSubtreeIfNeeded()
            guard original.pageIndex == 0 else { throw TrialError.original }
        }
        try await inspect(marker: marker)
        if interrupt {
            print("LAB:verified")
            fflush(nil)
            kill(getpid(), SIGKILL)
            throw TrialError.setup
        }
        // Deliberately revoke while a second web load is still outstanding.
        try web.display(slice, scheme: .dark, increasedContrast: false)
        owner.lock()
        guard (try? grant.check()) == nil, (try? owner.read(slice)) == nil, owner.isLocked,
            text.selectionStart == nil, web.web == nil, web.subviews.isEmpty, original.pageIndex == nil,
            let passageView = text.documentView as? NSTextView,
            passageView.string.isEmpty, passageView.selectedRange().length == 0,
            (passageView.accessibilityValue() ?? "").isEmpty,
            !host.title.contains(marker.uuidString),
            try peer.perform(.inspect).revision == other.revision,
            try ordinary.perform(.inspect).revision == ordinaryBook.revision
        else { throw TrialError.cleanup }
        try await inspect(marker: marker)
        try await owner.unlock()
        guard (try? owner.read(slice)) == nil, web.web == nil, !web.ready else { throw TrialError.isolation }
        try await verifyDisposal(marker: marker)
        try await inspect(marker: marker)
        print("LAB:verified")
    }

    private static func verifyDisposal(marker: UUID) async throws {
        let text: NativeReader
        let web: WebReaderTrial
        let original: OriginalReader
        let pdf: PDFView
        let passageView: NSTextView
        let permit: SessionPermit
        weak var disposed: WindowSession?
        do {
            let session = WindowSession(scope: .protected, authenticator: FixtureSession())
            disposed = session
            try await session.unlock()
            permit = try session.permit()
            let book = try await session.open(OpenPDF(data: ReferenceManual.pdf(.original, sentinel: marker)))
            let slice = try await session.slice(pages: 0..<4, for: book.revision)
            text = NativeReader(frame: bounds, owner: session)
            web = WebReaderTrial(frame: bounds, owner: session)
            original = OriginalReader(frame: bounds, owner: session)
            try text.display(slice, scheme: .dark, increasedContrast: false)
            try web.display(slice, scheme: .dark, increasedContrast: false)
            try original.display(book.revision, at: passage, scheme: .dark)
            guard let pageView = original.subviews.compactMap({ $0 as? PDFView }).first,
                pageView.document != nil, let view = text.documentView as? NSTextView,
                view.string.contains(marker.uuidString), web.web != nil
            else { throw TrialError.setup }
            pdf = pageView
            passageView = view
            withExtendedLifetime(session) {}
        }
        guard disposed == nil, (try? permit.check()) == nil, passageView.string.isEmpty,
            (passageView.accessibilityValue() ?? "").isEmpty, text.selectionStart == nil,
            web.web == nil, web.subviews.isEmpty, pdf.document == nil, original.pageIndex == nil
        else { throw TrialError.cleanup }
    }
}
