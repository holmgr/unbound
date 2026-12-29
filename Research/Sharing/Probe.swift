// Nonshipping, same-process experiment. Never accepts a source path.
import CoreGraphics
import Darwin
import Foundation
import UniformTypeIdentifiers
import os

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

private func inspect(_ bytes: Data, original: Data) -> String {
    if bytes.count > limit { return "overLimit \(bytes.count)" }
    guard bytes.starts(with: "%PDF-".utf8), let provider = CGDataProvider(data: bytes as CFData),
        CGPDFDocument(provider)?.numberOfPages == 1
    else { return "invalid \(bytes.count)" }
    return "\(bytes == original ? "identical" : "different") \(bytes.count)"
}

private func measureFile(_ url: URL, source: URL, original: Data) throws -> String {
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
    }
    return "\(same ? "same" : "different") \(inspect(bytes, original: original))"
}

private struct Delivery: Sendable {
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
            reply(bytes, nil)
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
            reply(source, inPlace, nil)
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

private func probe(_ name: String, directory: URL) throws -> String {
    let size =
        switch name {
        case "data-over", "file-over", "data-as-file": 1_048_576
        case "data-limit", "file-limit": limit
        default: 8192
        }
    let original = fixture(size: size)
    let source = directory.appending(component: "sentinel.pdf")
    try original.write(to: source, options: .withoutOverwriting)
    let delivery = Delivery()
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
    guard groups.count == 1, let group = groups.first, group.count == 1, let provider = group.first else {
        return "\(types) select none none 0 \(loads.withLock { $0 })"
    }
    let result = OSAllocatedUnfairLock(initialState: "unexpected")
    let revoked = OSAllocatedUnfairLock(initialState: false)
    let done = DispatchSemaphore(value: 0)
    let progress: Progress
    if !provider.registeredTypeIdentifiers.contains(UTType.pdf.identifier) {
        guard provider.registeredTypeIdentifiers == [UTType.url.identifier] else {
            return "\(types) select none none 0 \(loads.withLock { $0 })"
        }
        progress = provider.loadObject(ofClass: URL.self) { url, error in
            // This study neither validates publisher eligibility nor contacts the host.
            let candidate = error == nil && url?.scheme == "https" && url?.host != nil
            result.withLock { $0 = (candidate ? "unvalidatedCandidate" : "reject") + " none none 0" }
            done.signal()
        }
    } else if name == "in-place" || name == "fallback" {
        progress = provider.loadInPlaceFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) {
            url, opened, error in
            defer { done.signal() }
            guard let url, error == nil else { return }
            var failure: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { file in
                if let value = try? measureFile(file, source: source, original: original) {
                    result.withLock { $0 = (opened ? "inPlace " : "fallback ") + value }
                }
            }
            if failure != nil { result.withLock { $0 = "uncoordinated" } }
        }
    } else if ["copy", "file-limit", "file-over", "data-as-file", "vanished"].contains(name) {
        progress = provider.loadFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) { url, error in
            defer { done.signal() }
            if url == nil, itemUnavailable(error) {
                result.withLock { $0 = "unavailable none itemUnavailable 0" }
                return
            }
            guard let url, error == nil,
                let value = try? measureFile(url, source: source, original: original)
            else { return }
            result.withLock { $0 = "temporary " + value }
        }
    } else {
        progress = provider.loadDataRepresentation(forTypeIdentifier: UTType.pdf.identifier) { bytes, error in
            defer { done.signal() }
            let withdrawn = revoked.withLock { $0 }
            if bytes == nil, itemUnavailable(error) {
                let state = withdrawn ? "cancelled" : "unavailable"
                result.withLock { $0 = state + " none itemUnavailable 0" }
                return
            }
            guard let bytes, error == nil else { return }
            if withdrawn {
                result.withLock { $0 = "revoked none discarded \(bytes.count)" }
                return
            }
            let value = inspect(bytes, original: original)
            result.withLock { $0 = "data none " + value }
        }
    }
    if name == "cancel" || name == "late" {
        guard delivery.started.wait(timeout: .now() + 4) == .success else {
            throw CocoaError(.userCancelled)
        }
        revoked.withLock { $0 = true }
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
            throw CocoaError(.userCancelled)
        }
    }
    guard done.wait(timeout: .now() + 4) == .success else {
        progress.cancel()
        throw CocoaError(.userCancelled)
    }
    if name == "vanished" {
        guard !FileManager.default.fileExists(atPath: source.path) else { throw CocoaError(.fileReadUnknown) }
    } else {
        guard try Data(contentsOf: source) == original else { throw CocoaError(.fileReadCorruptFile) }
    }
    return "\(types) \(result.withLock { $0 }) \(loads.withLock { $0 })"
}

private func run() throws {
    guard CommandLine.arguments.count == 2 else { exit(2) }
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let summary = try probe(CommandLine.arguments[1], directory: directory)
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { throw CocoaError(.fileReadUnknown) }
    print(summary, usage.ru_maxrss)
}

do {
    try run()
} catch {
    exit(1)
}
