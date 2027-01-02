import Darwin
import Foundation
import UnboundCore
import UnboundFixtures

/// Always an ephemeral fixture. No destination, user filename or network adapter
/// can be supplied in the scenario. The child never attaches to a running GUI process.
enum ColdRestart {
    static let operations: [Operation] =
        [
            .recoverCommit, .recoverStage, .recoverRename, .recoverCheck, .recoverJournal, .recoverWithdrawal,
            .recoverPurge,
            .recoverLocal, .recoverPassage, .recoverOfflineVersion,
            .recoverLease, .recoverLibrarySetup, .importInterrupted, .importCommitted, .importOffline,
            .recoverImportedCommit, .recoverImportedReceipt,
        ] + PrivateRemovalRestart.operations
    enum Phase: String, Sendable { case write, inspect }
    private static let instant = Date(timeIntervalSince1970: 1_700_000_000)
    private static let target = SourcePosition(page: 1, offset: 322)

    @MainActor static func run(_ operation: Operation, profile: URL, session: WindowSession) async throws {
        let permit = try session.permit()
        guard session.scope == .ordinary else { throw ReadingError.restricted }
        if operation == .recoverLease {
            try await LeaseRestart.run(profile, session: session)
            return
        }
        if [
            .recoverLibrarySetup, .importInterrupted, .importCommitted, .importOffline,
            .recoverImportedCommit, .recoverImportedReceipt,
        ].contains(operation) {
            for phase in [Phase.write, .inspect, .inspect] {
                try await launch(operation, phase, profile)
                try session.validate(permit)
            }
            try FileManager.default.removeItem(at: profile.appending(component: operation.rawValue))
            return
        }
        for phase in [Phase.write, .inspect] {
            try await launch(operation, phase, profile)
            try session.validate(permit)
        }
        if operation == .recoverOfflineVersion {
            let root = profile.appending(component: operation.rawValue)
            try await OfflineVersionRestart.verifyDefault(root, session: session)
            try FileManager.default.removeItem(at: root)
            return
        }
        if operation == .recoverLocal || operation == .recoverPassage {
            if operation == .recoverLocal {
                try await LocalRestart.inspect(profile, session: session)
            } else {
                try await PassageRestart.inspect(profile, session: session)
            }
            try FileManager.default.removeItem(at: profile.appending(component: operation.rawValue))
            return
        }
        if [.recoverCheck, .recoverJournal, .recoverWithdrawal, .recoverPurge].contains(operation)
            || PrivateRemovalRestart.operations.contains(operation)
        {
            try FileManager.default.removeItem(at: profile.appending(component: operation.rawValue))
            return
        }
        let store = LibraryStore(root: profile, scope: .ordinary, now: { instant })
        try await check(store, session: session)
    }

    static func launch(_ operation: Operation, _ phase: Phase, _ profile: URL) async throws {
        guard let executable = Bundle.main.executableURL else { throw InputError.profileFailure }
        let success = await withCheckedContinuation { finished in
            DispatchQueue.global(qos: .userInitiated).async {
                let child = Process()
                let done = DispatchSemaphore(value: 0)
                let pipe = Pipe()
                child.executableURL = executable
                child.arguments = ["--cold-worker", operation.rawValue, phase.rawValue]
                child.currentDirectoryURL = profile
                child.standardInput = pipe
                child.standardOutput = FileHandle.nullDevice
                child.standardError = FileHandle.nullDevice
                child.terminationHandler = { _ in done.signal() }
                do {
                    try child.run()
                    let proof = "\(getpid()) \(profile.lastPathComponent)"
                    try pipe.fileHandleForWriting.write(contentsOf: Data(proof.utf8))
                    try pipe.fileHandleForWriting.close()
                } catch {
                    if child.isRunning { child.terminate() }
                    return finished.resume(returning: false)
                }
                guard done.wait(timeout: .now() + 8) == .success else {
                    if child.isRunning { kill(child.processIdentifier, SIGKILL) }
                    _ = done.wait(timeout: .now() + 2)
                    return finished.resume(returning: false)
                }
                let expected =
                    phase == .write
                    ? child.terminationReason == .uncaughtSignal && child.terminationStatus == SIGKILL
                    : child.terminationReason == .exit && child.terminationStatus == 0
                finished.resume(returning: expected)
            }
        }
        guard success else { throw InputError.profileFailure }
    }

    @MainActor static func worker(_ args: [String]) async throws {
        guard args.count == 3, let operation = Operation(rawValue: args[1]),
            operations.contains(operation),
            let phase = Phase(rawValue: args[2])
        else { throw InputError.invalidInput }
        let files = FileManager.default
        let profile = URL(filePath: files.currentDirectoryPath, directoryHint: .isDirectory)
        let name = profile.lastPathComponent
        let attributes = try files.attributesOfItem(atPath: profile.path)
        guard name.hasPrefix("unbound-"), let id = UUID(uuidString: String(name.dropFirst(8))),
            name == "unbound-" + id.uuidString,
            profile.deletingLastPathComponent().resolvingSymlinksInPath().path
                == files.temporaryDirectory.resolvingSymlinksInPath().path,
            attributes[.ownerAccountID] as? UInt32 == getuid(),
            attributes[.posixPermissions] as? Int == 0o700,
            FileHandle.standardInput.readData(ofLength: 128) == Data("\(getppid()) \(name)".utf8)
        else { throw InputError.profileFailure }
        if [.importInterrupted, .importCommitted, .importOffline].contains(operation) {
            return try await importWorker(
                operation, phase, root: profile.appending(component: operation.rawValue))
        }
        if operation == .recoverLibrarySetup {
            return try recoverLibrarySetup(phase, root: profile.appending(component: operation.rawValue))
        }
        if operation == .recoverImportedCommit || operation == .recoverImportedReceipt {
            return try ImportedRetirementRestart.worker(operation, phase, profile: profile)
        }
        if PrivateRemovalRestart.operations.contains(operation) {
            return try await PrivateRemovalRestart.worker(operation, phase, profile: profile)
        }
        if operation == .recoverLease {
            return try await LeaseRestart.worker(phase, profile: profile)
        }
        if operation == .recoverOfflineVersion {
            return try await OfflineVersionRestart.worker(phase, profile: profile)
        }
        if operation == .recoverPassage {
            return try await PassageRestart.worker(phase, profile: profile)
        }
        if operation == .recoverLocal {
            return try await LocalRestart.worker(phase, profile: profile)
        }
        if [.recoverCheck, .recoverJournal, .recoverWithdrawal, .recoverPurge].contains(operation) {
            return try await PolicyRestart.worker(operation, phase: phase, profile: profile)
        }
        let store = LibraryStore(root: profile, scope: .ordinary, now: { instant })
        let session = WindowSession(scope: .ordinary)
        let grant = try session.permit()
        if phase == .inspect {
            let report = try await store.recover(permit: grant)
            guard report.stages == (operation == .recoverStage ? 1 : 0),
                report.orphans == (operation == .recoverRename ? 1 : 0),
                report.missing == 0, report.interrupted == 0
            else { throw InputError.profileFailure }
            try await check(store, session: session)
            session.close()
            return
        }

        let ids = try await store.documentIDs(permit: grant)
        let document: UUID
        if let existing = ids.first {
            document = existing
        } else {
            let link = try PublisherURL("https://manuals.example.com/guide")
            let response = Representation(
                effective: link, headers: ["Cache-Control": "private"], requested: instant, received: instant)
            let transfer = try await store.startLink(link, response: response, permit: grant)
            try await store.append(ReferenceManual.pdf(.original), to: transfer.ticket)
            document = try await store.finishLink(transfer).item.id
            _ = try await store.pin(document, enabled: true, permit: grant)
        }
        try await session.openSaved(document, from: store)
        try await session.showPage(1, at: target)
        try session.perform(.mode(.original))
        try await store.save(session.captureProgress(.focusedNavigation))
        if operation != .recoverCommit {
            let ticket = try await store.begin(permit: grant)
            try await store.append(ReferenceManual.pdf(.inserted), to: ticket)
            _ = try await store.seal(ticket)
            if operation == .recoverRename {
                let verified = try await store.verify(ticket)
                try await store.install(verified)
            }
        }
        stopFixtureProcess()
    }

    @MainActor private static func check(_ store: LibraryStore, session: WindowSession) async throws {
        let grant = try session.permit()
        let ids = try await store.documentIDs(permit: grant)
        guard ids.count == 1, let id = ids.first else { throw InputError.profileFailure }
        let item = try await store.item(id, permit: grant)
        let reading = try await session.openSaved(id, from: store)
        guard item.isPinned, item.reuse == .offline, reading.revision == item.revision,
            reading.mode == .original, reading.anchor == target,
            try session.originalBytes(for: reading.revision) == ReferenceManual.pdf(.original)
        else { throw InputError.profileFailure }
    }
}

extension ColdRestart {
    /// A killed setup must resume the same identity, then reopen without setup.
    private static func recoverLibrarySetup(_ phase: Phase, root: URL) throws {
        let library = ImportedLibrary(support: root)
        let expected = root.appending(component: "expected")
        let old = root.appending(component: "Unbound")
        let sentinel = old.appending(component: "fixture")
        if phase == .write {
            try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
            _ = try library.create { id in
                let bytes = Data(id.uuidString.utf8)
                try bytes.write(to: expected)
                try bytes.write(to: sentinel)
                stopFixtureProcess()
            }
            throw InputError.profileFailure
        }
        let bytes = try Data(contentsOf: expected)
        let resumed = root.appending(component: "resumed")
        let id: UUID
        if FileManager.default.fileExists(atPath: resumed.path) {
            id = try library.open()
        } else {
            do {
                _ = try library.open()
                throw InputError.profileFailure
            } catch StorageFailure.notFound {
                id = try library.create()
            }
            try Data().write(to: resumed, options: .withoutOverwriting)
        }
        guard Data(id.uuidString.utf8) == bytes, try Data(contentsOf: sentinel) == bytes,
            try library.open() == id
        else { throw InputError.profileFailure }
    }
}
