// Nonshipping, same-process experiment. Never accepts a source path.
import CoreGraphics
import Darwin
import Foundation
import UniformTypeIdentifiers
import os

private enum ProbeFailure: Int32, Error {
    case startTimeout = 10
    case replyTimeout = 11
    case callbackTimeout = 12
    case sourceIntegrity = 13
}

private let limit = 256 * 1024

// One blank page. Padding precedes the xref so the trailer remains near EOF.
private func fixture(size: Int, width: Int = 72) -> Data {
    var pdf = "%PDF-1.4\n"
    var xref = "xref\n0 4\n0000000000 65535 f \n"
    let objects = [
        "/Type /Catalog /Pages 2 0 R",
        "/Type /Pages /Count 1 /Kids [3 0 R]",
        "/Type /Page /Parent 2 0 R /MediaBox [0 0 \(width) 72] /Resources << >>",
    ]
    for (index, object) in objects.enumerated() {
        xref += String(format: "%010d 00000 n \n", pdf.utf8.count)
        pdf += "\(index + 1) 0 obj\n<< \(object) >>\nendobj\n"
    }
    xref += "trailer\n<< /Size 4 /Root 1 0 R >>\nstartxref\n"
    let offset = size - xref.utf8.count - "0000000000\n%%EOF\n".utf8.count
    pdf += String(repeating: " ", count: offset - pdf.utf8.count)
    return Data((pdf + xref + String(format: "%010d\n%%%%EOF\n", offset)).utf8)
}

private enum Stage: String, Sendable {
    case entry, inspection, publication
}

private struct Observation: Sendable {
    private enum Callback: String {
        case none, success, error, invalid
    }

    private struct State {
        var withdrawn = false
        var callback = Callback.none
        var summary = "unexpected"
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    let withdrawAt: Stage?
    func report(loads: Int) -> String {
        state.withLock { "\($0.summary) \(loads) callback=\($0.callback.rawValue)" }
    }

    func recordCallback(hasValue: Bool, error: Error?) {
        // Record only presence, before any withdrawal check or content access.
        let callback: Callback =
            switch (hasValue, error != nil) {
            case (true, false): .success
            case (false, true): .error
            default: .invalid
            }
        state.withLock { $0.callback = callback }
    }

    func receivedURL(_ url: URL?, error: Error?) -> URL? {
        recordCallback(hasValue: url != nil, error: error)
        guard canContinue(.entry) else { return nil }
        guard let url, error == nil else {
            let failure = itemUnavailable(error) ? "itemUnavailable" : "callbackError"
            publish("unavailable none \(failure) 0")
            return nil
        }
        return url
    }

    func withdraw() {
        state.withLock { $0.withdrawn = true }
    }

    func canContinue(_ stage: Stage, count: Int = 0, unavailable: Bool = false) -> Bool {
        // Inject withdrawal at a deterministic boundary, independent of provider cancellation.
        if withdrawAt == stage { withdraw() }
        return state.withLock {
            guard $0.withdrawn else { return true }
            $0.summary =
                unavailable
                ? "cancelled none itemUnavailable 0" : "revoked \(stage.rawValue) discarded \(count)"
            return false
        }
    }

    func publish(_ value: String) {
        if withdrawAt == .publication { withdraw() }
        // Serialize the final eligibility check and the result write with withdrawal.
        state.withLock { $0.summary = $0.withdrawn ? "revoked publication discarded 0" : value }
    }
}

private func inspect(_ bytes: Data, original: Data, observation: Observation) -> String? {
    if bytes.count > limit { return "overLimit \(bytes.count)" }
    guard bytes.starts(with: "%PDF-".utf8), let provider = CGDataProvider(data: bytes as CFData),
        CGPDFDocument(provider)?.numberOfPages == 1
    else { return "invalid \(bytes.count)" }
    guard observation.canContinue(.inspection, count: bytes.count) else { return nil }
    return "\(bytes == original ? "identical" : "different") \(bytes.count)"
}

private func measureFile(_ url: URL, source: URL, original: Data, observation: Observation) throws -> String?
{
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    var received = stat()
    var sent = stat()
    guard fstat(file.fileDescriptor, &received) == 0, stat(source.path, &sent) == 0 else {
        throw CocoaError(.fileReadUnknown)
    }
    let same = received.st_dev == sent.st_dev && received.st_ino == sent.st_ino
    var bytes = Data()
    while bytes.count <= limit,
        let chunk = try file.read(upToCount: min(16_384, limit + 1 - bytes.count)), !chunk.isEmpty
    {
        bytes.append(chunk)
        guard observation.canContinue(.inspection, count: bytes.count) else { return nil }
    }
    guard let value = inspect(bytes, original: original, observation: observation) else { return nil }
    return "\(same ? "same" : "different") \(value)"
}

private struct Delivery: Sendable {
    let deny: Bool
    let loads = OSAllocatedUnfairLock(initialState: 0)
    let started = DispatchSemaphore(value: 0)
    let attempted = DispatchSemaphore(value: 0)
    let lateReply = OSAllocatedUnfairLock<(@Sendable () -> Void)?>(initialState: nil)
}

private func offers(_ name: String, source: URL, original: Data, delivery: Delivery) -> [NSExtensionItem] {
    let loads = delivery.loads
    let provider = NSItemProvider()
    provider.suggestedName = "sentinel"
    func register(_ type: String, _ bytes: Data, on item: NSItemProvider) {
        item.registerDataRepresentation(forTypeIdentifier: type, visibility: .ownProcess) { reply in
            loads.withLock { $0 += 1 }
            if delivery.deny {
                reply(nil, CocoaError(.fileReadNoPermission, userInfo: [NSURLErrorKey: source]))
            } else {
                reply(bytes, nil)
            }
            return nil
        }
    }
    let item = NSExtensionItem()
    let pdf = UTType.pdf.identifier
    switch name {
    case "link", "alternatives":
        register(UTType.url.identifier, Data("https://sentinel.invalid/document.pdf".utf8), on: provider)
        if name == "alternatives" { register(pdf, original, on: provider) }
    case "file-url", "disguised-file":
        let type = name == "file-url" ? UTType.fileURL : .url
        register(type.identifier, source.dataRepresentation, on: provider)
    case "unknown":
        register("org.example.sentinel", original, on: provider)
    case "generated":
        register(pdf, fixture(size: original.count, width: 73), on: provider)
    case "malformed":
        register(pdf, Data("<html>".utf8), on: provider)
    case "data", "data-limit", "data-over", "data-as-file":
        register(pdf, original, on: provider)
    case "provider-error":
        provider.registerDataRepresentation(forTypeIdentifier: pdf, visibility: .ownProcess) { reply in
            loads.withLock { $0 += 1 }
            reply(nil, CocoaError(.fileReadNoPermission, userInfo: [NSURLErrorKey: source]))
            return nil
        }
    case "cancel", "late":
        provider.registerDataRepresentation(forTypeIdentifier: pdf, visibility: .ownProcess) { reply in
            loads.withLock { $0 += 1 }
            let pending = Progress(totalUnitCount: 1)
            let attempted = delivery.attempted
            let send: @Sendable () -> Void = {
                reply(original, nil)
                attempted.signal()
            }
            if name == "cancel" {
                pending.cancellationHandler = send
            } else {
                delivery.lateReply.withLock { $0 = send }
            }
            delivery.started.signal()
            return pending
        }
    case "text-companion", "empty-first":
        register(pdf, original, on: provider)
        item.attachments = [provider]
        let other = NSExtensionItem()
        if name == "empty-first" {
            other.attachments = []
            return [other, item]
        }
        other.attributedContentText = NSAttributedString(string: "sentinel")
        return [item, other]
    case "multiple", "split", "mixed", "mixed-split":
        let second = NSItemProvider()
        register(pdf, original, on: provider)
        if name == "mixed" {
            register(UTType.plainText.identifier, Data("sentinel".utf8), on: second)
        } else if name == "mixed-split" {
            register(UTType.url.identifier, Data("https://sentinel.invalid/".utf8), on: second)
        } else {
            register(pdf, original, on: second)
        }
        if name == "multiple" || name == "mixed" {
            item.attachments = [provider, second]
            return [item]
        }
        let other = NSExtensionItem()
        item.attachments = [provider]
        other.attachments = [second]
        return name == "mixed-split" ? [other, item] : [item, other]
    default:
        let inPlace = name == "in-place"
        provider.registerFileRepresentation(
            forTypeIdentifier: pdf, fileOptions: inPlace ? .openInPlace : [], visibility: .ownProcess
        ) { reply in
            loads.withLock { $0 += 1 }
            if delivery.deny {
                reply(nil, false, CocoaError(.fileReadNoPermission, userInfo: [NSURLErrorKey: source]))
            } else {
                reply(source, inPlace, nil)
            }
            return nil
        }
    }
    item.attachments = [provider]
    return [item]
}

private func itemUnavailable(_ error: Error?) -> Bool {
    guard let failure = error as NSError? else { return false }
    return failure.domain == NSItemProvider.errorDomain
        && failure.code == NSItemProvider.ErrorCode.itemUnavailableError.rawValue
}

private func probe(_ name: String, withdrawal: Stage?, deny: Bool, directory: URL) throws -> String {
    let size =
        switch name {
        case "data-over", "file-over", "data-as-file": 1_048_576
        case "data-limit", "file-limit": limit
        default: withdrawal == .inspection && ["copy", "in-place", "fallback"].contains(name) ? 65_536 : 8192
        }
    let original = fixture(size: size)
    let source = directory.appending(component: "sentinel.pdf")
    try original.write(to: source, options: .withoutOverwriting)
    let delivery = Delivery(deny: deny)
    let loads = delivery.loads
    let items = offers(name, source: source, original: original, delivery: delivery)
    if name == "vanished" { try FileManager.default.removeItem(at: source) }
    let groups = items.map { $0.attachments ?? [] }
    let counts = groups.map { String($0.count) }.joined(separator: ",")
    let known = [
        UTType.pdf.identifier: "pdf", UTType.url.identifier: "url", UTType.fileURL.identifier: "fileURL",
        UTType.plainText.identifier: "text",
    ]
    let identifiers = groups.map { group in
        if group.isEmpty { return "-" }
        return group.map { provider in
            provider.registeredTypeIdentifiers.map { known[$0] ?? "other" }.joined(separator: ",")
        }.joined(separator: "/")
    }.joined(separator: "|")
    let types = "items=\(items.count) attachments=\(counts) \(identifiers)"
    let observation = Observation(withdrawAt: withdrawal)
    var report: String { "\(types) \(observation.report(loads: loads.withLock { $0 }))" }
    guard groups.count == 1, let group = groups.first, group.count == 1, let provider = group.first,
        provider.registeredTypeIdentifiers.contains(UTType.pdf.identifier)
            || provider.registeredTypeIdentifiers == [UTType.url.identifier]
    else {
        observation.publish("select none none 0")
        return report
    }
    let done = DispatchSemaphore(value: 0)
    let progress: Progress
    if provider.registeredTypeIdentifiers == [UTType.url.identifier] {
        progress = provider.loadObject(ofClass: URL.self) { url, error in
            defer { done.signal() }
            guard let url = observation.receivedURL(url, error: error) else { return }
            // This study neither validates publisher eligibility nor contacts the host.
            let scheme = url.scheme
            guard observation.canContinue(.inspection) else { return }
            let candidate = scheme == "https" && url.host != nil
            observation.publish((candidate ? "unvalidatedCandidate" : "reject") + " none none 0")
        }
    } else if name == "in-place" || name == "fallback" {
        progress = provider.loadInPlaceFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) {
            url, opened, error in
            defer { done.signal() }
            guard let url = observation.receivedURL(url, error: error) else { return }
            var failure: NSError?
            var measured: String?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { file in
                measured = try? measureFile(
                    file, source: source, original: original, observation: observation)
            }
            guard failure == nil, let measured else { return }
            observation.publish((opened ? "inPlace " : "fallback ") + measured)
        }
    } else if ["copy", "file-limit", "file-over", "data-as-file", "vanished"].contains(name) {
        progress = provider.loadFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) { url, error in
            defer { done.signal() }
            guard let url = observation.receivedURL(url, error: error),
                let value = try? measureFile(
                    url, source: source, original: original, observation: observation)
            else { return }
            observation.publish("temporary " + value)
        }
    } else {
        progress = provider.loadDataRepresentation(forTypeIdentifier: UTType.pdf.identifier) { bytes, error in
            defer { done.signal() }
            observation.recordCallback(hasValue: bytes != nil, error: error)
            let unavailable = bytes == nil && itemUnavailable(error)
            guard observation.canContinue(.entry, count: bytes?.count ?? 0, unavailable: unavailable)
            else { return }
            if unavailable {
                observation.publish("unavailable none itemUnavailable 0")
                return
            }
            guard let bytes, error == nil,
                let value = inspect(bytes, original: original, observation: observation)
            else { return }
            observation.publish("data none " + value)
        }
    }
    if name == "cancel" || name == "late" {
        guard delivery.started.wait(timeout: .now() + 4) == .success else {
            throw ProbeFailure.startTimeout
        }
        observation.withdraw()
        if name == "cancel" {
            progress.cancel()
        } else {
            // Withdraw local interest while letting the provider complete normally.
            let reply = delivery.lateReply.withLock { value in
                defer { value = nil }
                return value
            }
            reply?()
        }
        guard delivery.attempted.wait(timeout: .now() + 4) == .success else {
            throw ProbeFailure.replyTimeout
        }
    }
    guard done.wait(timeout: .now() + 4) == .success else {
        progress.cancel()
        throw ProbeFailure.callbackTimeout
    }
    if name == "vanished" {
        guard !FileManager.default.fileExists(atPath: source.path) else { throw ProbeFailure.sourceIntegrity }
    } else {
        guard (try? Data(contentsOf: source)) == original else { throw ProbeFailure.sourceIntegrity }
    }
    return report
}

private func run() throws {
    let arguments = CommandLine.arguments
    let withdrawal = arguments.count >= 3 ? Stage(rawValue: arguments[2]) : nil
    let deny = arguments.count == 4 && arguments[3] == "deny"
    guard arguments.count == 2 || (withdrawal != nil && (arguments.count == 3 || deny)) else { exit(2) }
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let summary = try probe(arguments[1], withdrawal: withdrawal, deny: deny, directory: directory)
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { throw CocoaError(.fileReadUnknown) }
    print(summary, usage.ru_maxrss)
}

do {
    try run()
} catch let failure as ProbeFailure {
    exit(failure.rawValue)
} catch {
    exit(1)
}
