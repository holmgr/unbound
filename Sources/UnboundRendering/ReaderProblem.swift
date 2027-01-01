import UnboundCore

public enum ReaderProblem: Equatable, Sendable {
    case missing, permission, invalid, tooLarge, password, changed, unavailable, display, drop
    case retention, progress, bookmark, linkSettings, differentFile, webLocation, paste, previousVersion
    case savedAccessChanged
    case publisher(PublisherProblem)
}

extension ReaderProblem {
    init(opening error: any Error) {
        switch error {
        case LocalFailure.missing: self = .missing
        case LocalFailure.permission, LocalFailure.staleGrant: self = .permission
        case LocalFailure.tooLarge, PDFReadError.tooLarge: self = .tooLarge
        case LocalFailure.changed: self = .changed
        case PDFReadError.passwordRequired: self = .password
        case PDFReadError.invalid, LocalFailure.notRegular: self = .invalid
        default: self = .unavailable
        }
    }
}
