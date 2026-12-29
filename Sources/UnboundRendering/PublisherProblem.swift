import Foundation
import UnboundCore

public enum PublisherProblem: Equatable, Sendable {
    case offline, timeout, missing, authentication, untrusted, destination, incomplete, unreadable
    case downloadLimit, outOfSpace, storage, changed, restricted, unavailable

    init(_ error: any Error) {
        switch error {
        case TransportFailure.offline, LinkFailure.resolutionFailed: self = .offline
        case TransportFailure.timedOut: self = .timeout
        case TransportFailure.notFound: self = .missing
        case TransportFailure.authentication, LinkFailure.credentials: self = .authentication
        case TransportFailure.untrusted: self = .untrusted
        case TransportFailure.redirectLimit, is LinkFailure: self = .destination
        case TransportFailure.truncated, TransportFailure.invalidResponse: self = .incomplete
        case TransportFailure.notPDF, PDFReadError.invalid: self = .unreadable
        case StorageFailure.downloadLimit: self = .downloadLimit
        case StorageFailure.outOfSpace: self = .outOfSpace
        case is StorageFailure: self = .storage
        case ReadingError.stale: self = .changed
        case ReadingError.restricted: self = .restricted
        default: self = .unavailable
        }
    }
}
