import Foundation

/// The device-local control item contains no document information or key material.
struct PrivateEnrollment: Equatable, Sendable {
    enum Phase: String, Sendable { case enrolling, active, retiring }
    let id: UUID
    let phase: Phase

    init(id: UUID, phase: Phase) {
        self.id = id
        self.phase = phase
    }

    var record: Data { Data("1/\(phase.rawValue)/\(id.uuidString)".utf8) }

    init(record: Data) throws {
        guard record.count <= 48, let value = String(data: record, encoding: .utf8) else {
            throw StorageFailure.corrupt
        }
        let fields = value.split(separator: "/", omittingEmptySubsequences: false)
        guard fields.count == 3, fields[0] == "1", let phase = Phase(rawValue: String(fields[1])),
            let id = UUID(uuidString: String(fields[2]))
        else { throw StorageFailure.corrupt }
        self.init(id: id, phase: phase)
        guard self.record == record else { throw StorageFailure.corrupt }
    }

    func transition(to next: Phase) throws -> Self {
        switch (phase, next) {
        case (.enrolling, .active), (.enrolling, .retiring), (.active, .retiring):
            return Self(id: id, phase: next)
        default:
            throw StorageFailure.conflict
        }
    }

    func requireRetirement(of receipt: UUID) throws {
        guard phase == .retiring, receipt == id else { throw StorageFailure.conflict }
    }
}

enum ImportedKeychain {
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
