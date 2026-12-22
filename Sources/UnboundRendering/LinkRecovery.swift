import Foundation
import UnboundCore

struct LinkRecovery {
    let problem: ReaderProblem
    let retry: ReaderRequest
    var host: String?
}

extension ReaderRequest {
    @MainActor
    func linkRecovery(
        _ failure: Error, session: WindowSession, store: LibraryStore?, permit: SessionPermit,
        openingHost: String?
    ) async -> LinkRecovery? {
        switch self {
        case .linked(let document, let restoring, let explicit):
            guard let store else { return nil }
            if explicit {
                return LinkRecovery(
                    problem: .publisher(PublisherProblem(failure)), retry: self, host: openingHost)
            }
            // Only a deliberate retry can reconnect a restored window.
            let item = try? await store.item(
                document, permit: permit, restoring: restoring ? session.id : nil)
            if let item, item.reuse == .connectionRequired {
                return LinkRecovery(
                    problem: .publisher(.restricted),
                    retry: .linked(document, restoring: restoring, reconnect: true), host: item.host)
            }
            return LinkRecovery(problem: .publisher(.storage), retry: self)
        case .publisher:
            let problem: ReaderProblem
            switch failure {
            case TransportFailure.tooLarge, PDFReadError.tooLarge: problem = .tooLarge
            case TransportFailure.notPDF, PDFReadError.invalid: problem = .invalid
            case PDFReadError.passwordRequired: problem = .password
            default: problem = .publisher(PublisherProblem(failure))
            }
            return LinkRecovery(problem: problem, retry: self)
        default: return nil
        }
    }
}
