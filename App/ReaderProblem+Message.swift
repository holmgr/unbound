import SwiftUI
import UnboundRendering

extension ReaderProblem {
    var message: LocalizedStringKey {
        switch self {
        case .missing: "The file has moved or is missing. Choose it again to continue."
        case .permission: "Access has expired. Choose the PDF again to allow reading."
        case .invalid: "This file isn’t a readable PDF. Check that the download finished."
        case .tooLarge: "This PDF exceeds the limit of 192 MiB or 20,000 pages."
        case .password: "This PDF needs a password. Open an unlocked copy to read it here."
        case .differentFile: "That file doesn’t match the saved PDF. Locate the original to keep your place."
        case .changed: "The PDF changed while opening. Try again when it has finished saving."
        case .webLocation:
            "This web location can’t be opened. Check the file or enter a public HTTPS link with Open URL."
        case .savedAccessChanged: "Access to the saved copy changed. Try opening it again."
        case .publisher(let failure): failure.message
        case .unavailable: "The PDF couldn’t be opened. Check that it’s available on this Mac."
        case .display: "This page couldn’t be displayed. Try another page or view."
        case .paste: "Paste a single public HTTPS link to a PDF, or choose Open URL."
        case .drop: "Drop one PDF or a link to a PDF. You can also use Open PDF or Open URL."
        case .previousVersion: "That version couldn’t be opened. Your current PDF is unchanged."
        case .retention: "Unbound couldn’t save or reload the file reference. You can keep reading."
        case .linkSettings: "The link change couldn’t be saved. Check available storage and try again."
        case .bookmark: "Your bookmark change couldn’t be saved. Check available storage and try again."
        case .progress: "Your position couldn’t be saved. Check available storage and try again."
        }
    }
}

extension PublisherProblem {
    var message: LocalizedStringKey {
        switch self {
        case .offline: "Can’t reach the publisher. Check your connection and try again."
        case .timeout: "The publisher took too long to respond. Try again in a moment."
        case .missing: "The PDF is missing at this address. Check the link with the publisher."
        case .authentication: "This link requires sign-in. Choose a public PDF link."
        case .untrusted: "The publisher’s secure connection couldn’t be verified. Check the address."
        case .destination: "The link leads to an unsupported address. Use a direct public HTTPS link."
        case .incomplete: "The download was interrupted. Try again to get the complete PDF."
        case .unreadable: "The publisher didn’t return a readable PDF. Check the link or try again later."
        case .downloadLimit:
            "This download would exceed the limit. Raise it or remove other downloads, then try again."
        case .outOfSpace: "This Mac is low on space. Free up space and try again."
        case .storage: "Unbound couldn’t access the saved PDF. Check your storage and try again."
        case .changed: "The publisher has a newer version. Review the update before opening it."
        case .restricted: "Connect to the publisher to verify this PDF before reopening it."
        case .unavailable: "The publisher couldn’t provide the PDF. Check the link and try again."
        }
    }
}
