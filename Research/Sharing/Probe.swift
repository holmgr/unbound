// Nonshipping, same-process experiment. Never accepts a source path.
import CoreGraphics
import Darwin
import Foundation
import UniformTypeIdentifiers
import os

private let limit = 256 * 1024

// One blank page. Padding precedes the xref so the trailer remains near EOF.
private func fixture(size: Int) -> Data {
    var pdf = "%PDF-1.4\n"
    var xref = "xref\n0 4\n0000000000 65535 f \n"
    let objects = [
        "/Type /Catalog /Pages 2 0 R",
        "/Type /Pages /Count 1 /Kids [3 0 R]",
        "/Type /Page /Parent 2 0 R /MediaBox [0 0 72 72] /Resources << >>",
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
    guard let provider = CGDataProvider(data: bytes as CFData), CGPDFDocument(provider)?.numberOfPages == 1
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

private func probe(_ name: String, directory: URL) throws -> String {
    let size = name == "file-over" ? 1_048_576 : name == "file-limit" ? limit : 8192
    let original = fixture(size: size)
    let source = directory.appending(component: "sentinel.pdf")
    try original.write(to: source, options: .withoutOverwriting)
    let provider = NSItemProvider()
    let loads = OSAllocatedUnfairLock(initialState: 0)
    let inPlace = name == "in-place"
    provider.registerFileRepresentation(
        forTypeIdentifier: UTType.pdf.identifier, fileOptions: inPlace ? .openInPlace : [],
        visibility: .ownProcess
    ) { reply in
        loads.withLock { $0 += 1 }
        reply(source, inPlace, nil)
        return nil
    }
    let types = provider.registeredTypeIdentifiers.map { $0 == UTType.pdf.identifier ? "pdf" : "other" }
    let result = OSAllocatedUnfairLock(initialState: "unavailable")
    let done = DispatchSemaphore(value: 0)
    let progress: Progress
    if inPlace || name == "fallback" {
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
            if failure != nil { result.withLock { $0 = "unavailable" } }
        }
    } else {
        progress = provider.loadFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) { url, error in
            defer { done.signal() }
            guard let url, error == nil,
                let value = try? measureFile(url, source: source, original: original)
            else { return }
            result.withLock { $0 = "temporary " + value }
        }
    }
    guard done.wait(timeout: .now() + 4) == .success else {
        progress.cancel()
        throw CocoaError(.userCancelled)
    }
    guard try Data(contentsOf: source) == original else { throw CocoaError(.fileReadCorruptFile) }
    return "\(types.joined(separator: ",")) \(result.withLock { $0 }) \(loads.withLock { $0 })"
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
