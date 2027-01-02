import Darwin
import Foundation
import os

extension ImportedLibrary {
    package enum RetirementStep: CaseIterable { case prepared, committed, key, contents, receipt, directory }

    private static let activeFolder = "Protected.noindex"
    private static let retiredFolder = "RemovingProtected.noindex"

    /// Pin the exact directory throughout the owner's confirmation and authentication.
    package struct Retirement: Sendable {
        fileprivate let owner: UUID
        fileprivate let state: PrivateEnrollment
        fileprivate let name: String?
        fileprivate let handle: FileHandle?
        fileprivate let intent: OSAllocatedUnfairLock<FileHandle?>

        fileprivate func consume() throws -> FileHandle {
            try intent.withLock { held in
                guard let lease = held else { throw StorageFailure.conflict }
                held = nil
                return lease
            }
        }
    }

    private func hold(_ url: URL, exclusive: Bool) throws -> FileHandle {
        try directory(url, exclusive: exclusive) { fd in
            let copy = fcntl(fd, F_DUPFD_CLOEXEC, 0)
            guard copy >= 0 else { throw Self.ioFailure() }
            return FileHandle(fileDescriptor: copy, closeOnDealloc: true)
        }
    }

    func privateFolder(owner: UUID) throws -> String? {
        let root = support.appending(component: live)
        let entries = Set(try FileManager.default.contentsOfDirectory(atPath: root.path))
        let ordinary: Set<String> = ["instance." + owner.uuidString, "Ordinary.noindex"]
        let extra = entries.subtracting(ordinary)
        if extra.isEmpty { return nil }
        guard extra.count == 1, let name = extra.first,
            name == Self.activeFolder || name == Self.retiredFolder
        else { throw StorageFailure.conflict }
        return name
    }

    package func reviewRetirement(using keys: ImportedKeychain) throws -> Retirement {
        try withWriter { owner in
            guard let state = try keys.control(), state.owner == owner, state.phase != .retiring else {
                throw StorageFailure.conflict
            }
            let name = try privateFolder(owner: owner)
            let root = support.appending(component: live)
            // Coordinate all reviews, including key-only cases, without holding the
            // writer lock during the owner's prompt. Closing the last copy releases it.
            let marker = root.appending(component: "instance." + owner.uuidString)
            let intent = try hold(marker, exclusive: true)
            let handle = try name.map { try hold(root.appending(component: $0), exclusive: false) }
            return Retirement(
                owner: owner, state: state, name: name, handle: handle,
                intent: OSAllocatedUnfairLock(initialState: intent))
        }
    }

    /// Reversing preparation requires a fresh review of the retired name and
    /// fresh owner authentication. A committed removal can never be reversed.
    func keepPrivate(_ review: Retirement, using keys: ImportedKeychain) throws {
        let intent = try review.consume()
        defer { withExtendedLifetime(intent) {} }
        try withWriter { owner in
            try verify(
                intent.fileDescriptor, at: support.appending(path: live + "/instance." + owner.uuidString))
            guard review.owner == owner, review.name == Self.retiredFolder,
                let held = review.handle, review.state.phase != .retiring,
                try keys.control() == review.state, try privateFolder(owner: owner) == review.name
            else { throw StorageFailure.conflict }
            let root = support.appending(component: live)
            let folder = root.appending(component: Self.retiredFolder)
            try directory(root) { parent in
                try directory(folder, exclusive: true) { fd in
                    try verify(held.fileDescriptor, at: folder)
                    let receipt = "setup." + review.state.id.uuidString
                    _ = try retirementContents(folder, fd: fd, receipt: receipt)
                    try Task.checkCancellation()
                    guard
                        renameatx_np(
                            parent, Self.retiredFolder, parent, Self.activeFolder, UInt32(RENAME_EXCL)) == 0,
                        fsync(parent) == 0
                    else { throw Self.ioFailure() }
                }
            }
        }
    }

    /// Requires a newly owner-authenticated removal context. No key lookup is needed.
    package func retire(
        _ review: Retirement, using keys: ImportedKeychain,
        checkpoint: (RetirementStep) throws -> Void = { _ in }
    ) throws {
        let intent = try review.consume()
        defer { withExtendedLifetime(intent) {} }
        try withWriter { owner in
            try verify(
                intent.fileDescriptor, at: support.appending(path: live + "/instance." + owner.uuidString))
            guard review.owner == owner, try keys.control() == review.state,
                try privateFolder(owner: owner) == review.name
            else { throw StorageFailure.conflict }
            let root = support.appending(component: live)
            let name = review.name ?? Self.retiredFolder
            let folder = root.appending(component: name)
            try directory(root) { parent in
                if let held = review.handle {
                    try verify(held.fileDescriptor, at: folder)
                } else {
                    guard mkdirat(parent, name, 0o700) == 0 else { throw Self.ioFailure() }
                }
                try directory(folder, exclusive: true) { fd in
                    let receipt = "setup." + review.state.id.uuidString
                    if try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty,
                        name == Self.retiredFolder || review.state.phase == .enrolling
                    {
                        guard mkdirat(fd, receipt, 0o700) == 0 else { throw Self.ioFailure() }
                    }
                    _ = try retirementContents(folder, fd: fd, receipt: receipt)
                    guard fsync(fd) == 0 else { throw Self.ioFailure() }
                    if name == Self.activeFolder {
                        guard renameatx_np(parent, name, parent, Self.retiredFolder, UInt32(RENAME_EXCL)) == 0
                        else { throw Self.ioFailure() }
                    }
                    guard fsync(parent) == 0 else { throw Self.ioFailure() }
                    try checkpoint(.prepared)
                    try verify(fd, at: root.appending(component: Self.retiredFolder))
                    guard try privateFolder(owner: owner) == Self.retiredFolder else {
                        throw StorageFailure.conflict
                    }
                    _ = try retirementContents(
                        root.appending(component: Self.retiredFolder), fd: fd, receipt: receipt)
                    _ = try keys.advance(review.state, to: .retiring)
                    try checkpoint(.committed)
                }
            }
        }
        try resumeRetirement(using: keys, checkpoint: checkpoint)
    }

    package func resumeRetirement(
        using keys: ImportedKeychain, checkpoint: (RetirementStep) throws -> Void = { _ in }
    ) throws {
        try withWriter { owner in
            let name = try privateFolder(owner: owner)
            guard let state = try keys.control(), state.phase == .retiring else {
                guard name != Self.retiredFolder else { throw StorageFailure.conflict }
                return
            }
            guard state.owner == owner, name != Self.activeFolder else { throw StorageFailure.conflict }
            let root = support.appending(component: live)
            try directory(root) { parent in
                if let name {
                    let folder = root.appending(component: name)
                    try directory(folder, exclusive: true) { fd in
                        if try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty {
                            try keys.requireKeyAbsent(state)
                        } else {
                            let receipt = "setup." + state.id.uuidString
                            let files = try retirementContents(folder, fd: fd, receipt: receipt)
                            try verify(fd, at: folder)
                            try keys.deleteKey(receipt: state.id)
                            try checkpoint(.key)
                            try keys.requireKeyAbsent(state)
                            for file in files {
                                guard unlinkat(fd, file, 0) == 0 else { throw Self.ioFailure() }
                            }
                            guard fsync(fd) == 0 else { throw Self.ioFailure() }
                            try checkpoint(.contents)
                            guard unlinkat(fd, receipt, AT_REMOVEDIR) == 0, fsync(fd) == 0 else {
                                throw Self.ioFailure()
                            }
                            try checkpoint(.receipt)
                        }
                        try verify(fd, at: folder)
                        guard unlinkat(parent, name, AT_REMOVEDIR) == 0 else { throw Self.ioFailure() }
                    }
                }
                guard fsync(parent) == 0 else { throw Self.ioFailure() }
                try checkpoint(.directory)
                guard try privateFolder(owner: owner) == nil else { throw StorageFailure.conflict }
                try keys.finish(state)
            }
        }
    }

    /// Reject ambiguous contents before issuing even the first key deletion.
    private func retirementContents(_ folder: URL, fd: Int32, receipt: String) throws -> Set<String> {
        var entries = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        guard entries.remove(receipt) != nil,
            entries.subtracting(["catalog.sqlite", "catalog.sqlite-wal", "catalog.sqlite-shm"]).allSatisfy(
                ImportedBody.isBodyName)
        else { throw StorageFailure.conflict }
        let marker = folder.appending(component: receipt)
        try directory(marker) { _ in
            guard try FileManager.default.contentsOfDirectory(atPath: marker.path).isEmpty
            else { throw StorageFailure.conflict }
        }
        for file in entries {
            var info = stat()
            guard fstatat(fd, file, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_nlink == 1,
                info.st_mode & S_IFMT == S_IFREG
            else { throw StorageFailure.conflict }
        }
        return entries
    }
}
