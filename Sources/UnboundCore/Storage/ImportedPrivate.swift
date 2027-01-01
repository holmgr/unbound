import Darwin
import Foundation

extension ImportedLibrary {
    package enum EnrollmentStep: CaseIterable { case intent, receipt, key, catalog, activation }

    static func privateProof(owner: UUID, setup: UUID) -> Data {
        Data("Unbound/ImportedLibrary/1/\(owner.uuidString)/\(setup.uuidString)".utf8)
    }

    /// The caller has already authenticated. An ordinary unlock cannot enroll.
    func openPrivate(using keys: ImportedKeychain) throws -> UUID {
        try validatePrivate(using: keys, setup: false, checkpoint: { _ in })
    }

    package func setUpPrivate(
        using keys: ImportedKeychain, checkpoint: (EnrollmentStep) throws -> Void = { _ in }
    ) throws -> UUID {
        try validatePrivate(using: keys, setup: true, checkpoint: checkpoint)
    }

    func requireReceipt(_ marker: URL) throws {
        do {
            try directory(marker) { _ in
                guard try FileManager.default.contentsOfDirectory(atPath: marker.path).isEmpty
                else { throw StorageFailure.conflict }
            }
        } catch { throw StorageFailure.conflict }
    }

    private func validatePrivate(
        using keys: ImportedKeychain, setup: Bool, checkpoint: (EnrollmentStep) throws -> Void
    ) throws -> UUID {
        try withCatalog(readOnly: !setup) { owner, generation in
            guard generation.kind != .ordinary else { throw StorageFailure.conflict }
            let root = support.appending(component: live)
            let folder = root.appending(component: "Protected.noindex")
            let manager = FileManager.default
            let entries = Set(try manager.contentsOfDirectory(atPath: root.path))
            let ordinary: Set<String> = ["instance." + owner.uuidString, "Ordinary.noindex"]
            let present = entries.contains(folder.lastPathComponent)
            guard entries == ordinary || entries == ordinary.union([folder.lastPathComponent]) else {
                throw StorageFailure.conflict
            }
            let state: PrivateEnrollment
            if let existing = try keys.control() {
                guard existing.owner == owner,
                    existing.phase == .active || (setup && existing.phase == .enrolling)
                else { throw StorageFailure.conflict }
                state = existing
            } else {
                guard !present else { throw StorageFailure.conflict }
                guard setup else { throw StorageFailure.notFound }
                state = try keys.begin(owner: owner)
                try checkpoint(.intent)
            }

            let enrolling = state.phase == .enrolling
            let receipt = "setup." + state.id.uuidString
            if !present {
                guard enrolling else { throw StorageFailure.corrupt }
                try keys.requireUnissued(state)
                try directory(root) { fd in
                    guard mkdirat(fd, folder.lastPathComponent, 0o700) == 0, fsync(fd) == 0
                    else { throw Self.ioFailure() }
                }
            }

            return try directory(folder, exclusive: true) { fd in
                let contents = try manager.contentsOfDirectory(atPath: folder.path)
                if contents.isEmpty && enrolling {
                    try keys.requireUnissued(state)
                    guard mkdirat(fd, receipt, 0o700) == 0 else { throw Self.ioFailure() }
                }
                let marker = folder.appending(component: receipt)
                try requireReceipt(marker)
                guard fsync(fd) == 0 else { throw Self.ioFailure() }
                try checkpoint(.receipt)
                // Never generate a replacement if even one catalog or recovery file exists.
                let canEnroll = enrolling && (contents.isEmpty || contents == [receipt])
                let key = try canEnroll ? keys.enroll(state) : keys.readKey(state)
                let permit = SessionPermit(key: key)
                defer { permit.revoke() }
                try checkpoint(.key)
                try catalog(
                    in: root, instance: state.id, preparing: enrolling, protection: (permit, owner),
                    expectedCapture: generation)
                try checkpoint(.catalog)
                try verify(fd, at: folder)
                try Task.checkCancellation()
                if enrolling {
                    try requireReceipt(marker)
                    try catalog(
                        in: root, instance: state.id, protection: (permit, owner), expectedCapture: generation
                    )
                    guard try privateFolder(owner: owner) == folder.lastPathComponent else {
                        throw StorageFailure.conflict
                    }
                    _ = try keys.advance(state, to: .active)
                    try checkpoint(.activation)
                }
                return state.id
            }
        }
    }
}
