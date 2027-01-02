import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// The device-local control item contains no document information or key material.
struct PrivateEnrollment: Equatable, Sendable {
    enum Phase: String, Sendable { case enrolling, active, retiring }
    let owner: UUID
    let id: UUID
    let phase: Phase

    init(owner: UUID, id: UUID, phase: Phase) {
        self.owner = owner
        self.id = id
        self.phase = phase
    }

    var record: Data { Data("1/\(phase.rawValue)/\(owner.uuidString)/\(id.uuidString)".utf8) }

    init(record: Data) throws {
        guard record.count <= 85, let value = String(data: record, encoding: .utf8) else {
            throw StorageFailure.corrupt
        }
        let fields = value.split(separator: "/", omittingEmptySubsequences: false)
        guard fields.count == 4, fields[0] == "1", let phase = Phase(rawValue: String(fields[1])),
            let owner = UUID(uuidString: String(fields[2])), let id = UUID(uuidString: String(fields[3]))
        else { throw StorageFailure.corrupt }
        self.init(owner: owner, id: id, phase: phase)
        guard self.record == record else { throw StorageFailure.corrupt }
    }

    func transition(to next: Phase) throws -> Self {
        switch (phase, next) {
        case (.enrolling, .active), (.enrolling, .retiring), (.active, .retiring):
            return Self(owner: owner, id: id, phase: next)
        default:
            throw StorageFailure.conflict
        }
    }

    func requireRetirement(of receipt: UUID) throws {
        guard phase == .retiring, receipt == id else { throw StorageFailure.conflict }
    }
}

/// Used synchronously under the exclusive fresh-store lease. The caller owns
/// authentication and must supply a fresh context for each authorized operation.
package struct ImportedKeychain {
    package protocol Items {
        func read(_ query: [String: Any]) -> (OSStatus, Data?)
        func add(_ attributes: [String: Any]) -> OSStatus
        func update(_ query: [String: Any], value: Data) -> OSStatus
        func delete(_ query: [String: Any]) -> OSStatus
    }

    private let identity: KeychainIdentity
    private let context: LAContext
    private let items: any Items

    package init(identity: KeychainIdentity, context: LAContext, items: any Items) {
        self.identity = identity
        self.context = context
        self.items = items
        context.interactionNotAllowed = true
    }

    enum Item {
        case control
        case key(UUID)

        var account: String {
            switch self {
            case .control: "control-v1"
            case .key(let id): "protected-key-v1." + id.uuidString
            }
        }
    }
}

extension ImportedKeychain {
    private func attributes(_ item: Item) -> [String: Any] {
        identity.importedItem(item, context: context)
    }

    private func read(_ item: Item) throws -> Data? {
        var query = attributes(item)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        let (status, data) = items.read(query)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data else { throw StorageFailure.unavailable }
        return data
    }

    func control() throws -> PrivateEnrollment? {
        try read(.control).map(PrivateEnrollment.init(record:))
    }

    func begin(owner: UUID) throws -> PrivateEnrollment {
        guard try control() == nil else { throw StorageFailure.conflict }
        let setup = PrivateEnrollment(owner: owner, id: UUID(), phase: .enrolling)
        var add = attributes(.control)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        add[kSecValueData as String] = setup.record
        try Task.checkCancellation()
        guard items.add(add) == errSecSuccess, try control() == setup else {
            throw StorageFailure.unavailable
        }
        return setup
    }

    func advance(_ expected: PrivateEnrollment, to phase: PrivateEnrollment.Phase) throws
        -> PrivateEnrollment
    {
        let next = try expected.transition(to: phase)
        guard try control() == expected else { throw StorageFailure.conflict }
        try Task.checkCancellation()
        guard items.update(attributes(.control), value: next.record) == errSecSuccess,
            try control() == next
        else { throw StorageFailure.unavailable }
        return next
    }

    func readKey(_ expected: PrivateEnrollment) throws -> SymmetricKey {
        guard expected.phase != .retiring, try control() == expected else { throw StorageFailure.conflict }
        guard var bytes = try read(.key(expected.id)) else { throw StorageFailure.notFound }
        defer { bytes.resetBytes(in: bytes.indices) }
        guard bytes.count == 32 else { throw StorageFailure.corrupt }
        try Task.checkCancellation()
        return SymmetricKey(data: bytes)
    }

    /// The caller must validate the empty or interrupted setup before enrollment.
    func enroll(_ setup: PrivateEnrollment) throws -> SymmetricKey {
        guard setup.phase == .enrolling else { throw StorageFailure.conflict }
        do {
            return try readKey(setup)
        } catch StorageFailure.notFound {
            guard
                let acl = SecAccessControlCreateWithFlags(
                    nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, nil)
            else { throw StorageFailure.unavailable }
            var bytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            defer { bytes.resetBytes(in: bytes.indices) }
            var add = attributes(.key(setup.id))
            add[kSecAttrAccessControl as String] = acl
            add[kSecValueData as String] = bytes
            try Task.checkCancellation()
            guard items.add(add) == errSecSuccess else { throw StorageFailure.unavailable }
            return try readKey(setup)
        }
    }

    func deleteKey(receipt: UUID) throws {
        guard let current = try control() else { throw StorageFailure.conflict }
        try current.requireRetirement(of: receipt)
        try KeychainIdentity.requireDeletion(items.delete(attributes(.key(receipt))))
    }

    func requireKeyAbsent(_ retirement: PrivateEnrollment) throws {
        guard retirement.phase == .retiring, try control() == retirement else {
            throw StorageFailure.conflict
        }
        // Never request the protected key's data during cold cleanup.
        let (status, _) = items.read(attributes(.key(retirement.id)))
        if status == errSecSuccess { throw StorageFailure.conflict }
        guard status == errSecItemNotFound else { throw StorageFailure.unavailable }
    }

    func finish(_ retirement: PrivateEnrollment) throws {
        try requireKeyAbsent(retirement)
        guard items.delete(attributes(.control)) == errSecSuccess, try control() == nil else {
            throw StorageFailure.unavailable
        }
    }
}

extension ImportedKeychain {
    func requireUnissued(_ setup: PrivateEnrollment) throws {
        guard setup.phase == .enrolling, try control() == setup else { throw StorageFailure.conflict }
        let (status, _) = items.read(attributes(.key(setup.id)))
        if status == errSecSuccess { throw StorageFailure.conflict }
        guard status == errSecItemNotFound else { throw StorageFailure.unavailable }
    }
}
