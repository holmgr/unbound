import Foundation
import LocalAuthentication
import Security
import UnboundCore
import UnboundFixtures

/// Model the control record and exact key account across processes. The random
/// key exists only in the initial worker. Cold cleanup cannot read it.
private final class FixtureEnrollmentItems: ImportedKeychain.Items {
    let control: URL
    let account: URL
    private var key: Data?

    init(root: URL) {
        control = root.appending(component: "control")
        account = root.appending(component: "account")
    }

    private func target(_ query: [String: Any]) -> String? {
        guard query[kSecAttrService as String] as? String == "org.example.Trial.ImportedLibrary"
        else { return nil }
        return query[kSecAttrAccount as String] as? String
    }

    func read(_ query: [String: Any]) -> (OSStatus, Data?) {
        guard let name = target(query) else { return (errSecParam, nil) }
        let isControl = name == "control-v1"
        let url = isControl ? control : account
        guard FileManager.default.fileExists(atPath: url.path) else { return (errSecItemNotFound, nil) }
        guard let bytes = try? Data(contentsOf: url) else { return (errSecNotAvailable, nil) }
        if isControl { return (errSecSuccess, bytes) }
        guard Data(name.utf8) == bytes else { return (errSecParam, nil) }
        guard query[kSecReturnData as String] as? Bool == true else { return (errSecSuccess, nil) }
        guard let key else { return (errSecInteractionNotAllowed, nil) }
        return (errSecSuccess, key)
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
        guard let name = target(attributes), let data = attributes[kSecValueData as String] as? Data
        else { return errSecParam }
        do {
            if name == "control-v1" {
                try data.write(to: control, options: .withoutOverwriting)
            } else {
                try Data(name.utf8).write(to: account, options: .withoutOverwriting)
                key = data
            }
            return errSecSuccess
        } catch { return errSecNotAvailable }
    }

    func update(_ query: [String: Any], value: Data) -> OSStatus {
        guard target(query) == "control-v1" else { return errSecParam }
        do {
            try value.write(to: control, options: .atomic)
            return errSecSuccess
        } catch { return errSecNotAvailable }
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        let status = read(query).0
        guard status == errSecSuccess else { return status }
        let isControl = target(query) == "control-v1"
        do {
            try FileManager.default.removeItem(at: isControl ? control : account)
            if !isControl { key = nil }
            return errSecSuccess
        } catch { return errSecNotAvailable }
    }
}

enum ImportedRetirementRestart {
    static func worker(_ operation: Operation, _ phase: ColdRestart.Phase, profile: URL) throws {
        let root = profile.appending(component: operation.rawValue)
        let expected = root.appending(component: "expected")
        let finished = root.appending(component: "finished")
        let active = root.appending(path: "UnboundLibrary.noindex/Protected.noindex")
        let retired = root.appending(path: "UnboundLibrary.noindex/RemovingProtected.noindex")
        let manager = FileManager.default
        let library = ImportedLibrary(support: root)
        guard
            let identity = KeychainIdentity(
                bundle: "org.example.Trial", application: "TEST.org.example.Trial")
        else { throw InputError.profileFailure }
        let items = FixtureEnrollmentItems(root: root)
        let context = LAContext()
        defer { context.invalidate() }
        let keys = ImportedKeychain(identity: identity, context: context, items: items)
        let atCommit = operation == .recoverImportedCommit
        if phase == .write {
            try manager.createDirectory(at: root, withIntermediateDirectories: false)
            let ordinary = try library.create()
            try Data(ordinary.uuidString.utf8).write(to: expected)
            _ = try library.setUpPrivate(using: keys)
            let review = try library.reviewRetirement(using: keys)
            try library.retire(review, using: keys) { step in
                if step == (atCommit ? .committed : .receipt) { stopFixtureProcess() }
            }
            throw InputError.profileFailure
        }
        let first = !manager.fileExists(atPath: finished.path)
        guard !manager.fileExists(atPath: active.path),
            manager.fileExists(atPath: retired.path) == first,
            manager.fileExists(atPath: items.account.path) == (first && atCommit),
            manager.fileExists(atPath: items.control.path) == first
        else { throw InputError.profileFailure }
        if first {
            guard try manager.contentsOfDirectory(atPath: retired.path).isEmpty == !atCommit
            else { throw InputError.profileFailure }
        }
        try library.resumeRetirement(using: keys)
        guard try Data(contentsOf: expected) == Data(library.open().uuidString.utf8),
            !manager.fileExists(atPath: items.control.path), !manager.fileExists(atPath: items.account.path),
            !manager.fileExists(atPath: retired.path), !manager.fileExists(atPath: active.path)
        else { throw InputError.profileFailure }
        if first { try Data().write(to: finished, options: .withoutOverwriting) }
    }
}
