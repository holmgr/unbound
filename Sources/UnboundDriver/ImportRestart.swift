import Foundation
import UnboundCore
import UnboundFixtures

extension ColdRestart {
    @MainActor static func importWorker(_ operation: Operation, _ phase: Phase, root: URL) async throws {
        let manager = FileManager.default
        let library = ImportedLibrary(support: root)
        let store = FileImport(library: library)
        let session = WindowSession(scope: .ordinary)
        let permit = try session.permit()
        let input = root.appending(component: "manual.pdf")
        let token = root.appending(component: "request")
        let acknowledged = root.appending(component: "acknowledged")
        let bytes = ReferenceManual.pdf(.original)
        func acknowledge(_ reading: ReadingSnapshot) throws {
            guard try session.originalBytes(for: reading.revision) == bytes,
                try Data(contentsOf: input) == bytes
            else { throw InputError.profileFailure }
            try manager.removeItem(at: input)
            try Data(reading.document.uuidString.utf8).write(to: acknowledged, options: .withoutOverwriting)
        }
        if phase == .write {
            try manager.createDirectory(at: root, withIntermediateDirectories: false)
            _ = try library.create()
            try bytes.write(to: input)
            let selection = try await store.select(input, using: LocalFiles(), permit: permit)
            try JSONEncoder().encode(selection.request).write(to: token)
            if operation == .importOffline {
                try acknowledge(await session.importPDF(selection, into: store))
                stopFixtureProcess()
            }
            _ = try await store.save(selection, permit: permit) { step in
                if step == (operation == .importInterrupted ? .installed : .committed) {
                    stopFixtureProcess()
                }
            }
            throw InputError.profileFailure
        }
        let request = try JSONDecoder().decode(ImportRequest.self, from: Data(contentsOf: token))
        let saved = try await store.outcome(request, permit: permit)
        if !manager.fileExists(atPath: acknowledged.path) {
            if operation == .importInterrupted, saved == nil {
                let retry = try await store.select(input, using: LocalFiles(), permit: permit, retry: request)
                try acknowledge(await session.importPDF(retry, into: store))
            } else if operation == .importCommitted, let saved {
                try acknowledge(await session.open(saved))
            } else {
                throw InputError.profileFailure
            }
        }
        guard !manager.fileExists(atPath: input.path),
            let offline = try await store.outcome(request, permit: permit),
            try Data(contentsOf: acknowledged) == Data(offline.document.uuidString.utf8)
        else { throw InputError.profileFailure }
        let reading = try await session.open(offline)
        guard try session.originalBytes(for: reading.revision) == bytes else {
            throw InputError.profileFailure
        }
    }
}
