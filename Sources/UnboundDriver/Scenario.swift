import Foundation
import UnboundCore

enum InputError: String, Error {
    case invalidInput, unsupportedVersion, unknownCommand, unknownScenario, profileFailure
}

enum Operation: String, CaseIterable, Codable {
    case read, copy, inspect, close, lock, unlock, cancelUnlock, openManual, openInvalid
    case advance, activity, deactivate, activate
    case recoverCommit, recoverStage, recoverRename, recoverCheck, recoverJournal, recoverWithdrawal,
        recoverPurge,
        recoverLocal, recoverBookmarks, recoverOfflineVersion,
        recoverLease, recoverPrivateRename, recoverPrivateKeyDeletion, recoverPrivateCleanup
    case addBookmark, visitBookmark, removeBookmark
    case limitToUsage, standardLimit, checkOverLimit
    case linkManual, check304, checkUpdate, checkOutage, cancelCheck, saveProgress, pin, later, viewUpdate,
        rollback, reopenLink, checkOnline, openOnline, manualUpdates, automaticUpdates, runSchedule
    case prepareReader, selectPassage, visitChapter, findPassage, findAbsent, dark, larger, original, reader
}

enum State: String, CaseIterable, Codable {
    case locked, closed, empty, ready
}

struct Scenario: Codable {
    let version: Int
    let scope: Protection?
    let steps: [Step]

    struct Step: Codable {
        let command: Operation?
        let milliseconds: Int?
        let expect: Expectation?
        let wait: State?
        let timeoutMS: Int?
    }

    struct Expectation: Codable {
        let error: ReadingError?
        let mode: ReadingMode?
        let appearance: Appearance?
        let pointSize: Int?
        let atPassage: Bool?
        let hasBookmark: Bool?
        let offlineReady: Bool?
        let pinned: Bool?
        let automaticUpdates: Bool?
        let checkDue: Bool?
        let downloads: Int?
        let atLimit: Bool?
        let edition: LinkState.Edition?
        let check: LinkState.Check?
        let update: LinkState.Update?

        func matches(_ reading: ReadingSnapshot?, offline: Bool, link: LinkState?) -> Bool {
            if let hasBookmark, hasBookmark != link?.hasBookmark { return false }
            if let pinned, pinned != link?.pinned { return false }
            if let automaticUpdates, automaticUpdates != link?.automaticUpdates { return false }
            if let downloads, downloads != link?.downloads { return false }
            if let atLimit, atLimit != link?.atLimit { return false }
            if let checkDue, checkDue != link?.checkDue { return false }
            if let edition, edition != link?.edition { return false }
            if let check, check != link?.check { return false }
            if let update, update != link?.update { return false }
            if let offlineReady, offlineReady != offline { return false }
            if let mode, reading?.mode != mode { return false }
            if let appearance, reading?.appearance != appearance { return false }
            if let pointSize, reading?.style.pointSize != pointSize { return false }
            if let atPassage {
                guard let reading else { return false }
                let positioned =
                    reading.anchor == SourcePosition(page: link?.edition == .inserted ? 2 : 1, offset: 322)
                if positioned != atPassage { return false }
            }
            return true
        }
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= 65_536,
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let version = object["version"] as? Int
        else { throw InputError.invalidInput }
        guard version == 1 else { throw InputError.unsupportedVersion }
        guard object.keys.allSatisfy(["version", "scope", "steps"].contains),
            let rows = object["steps"] as? [[String: Any]], (1...256).contains(rows.count)
        else { throw InputError.invalidInput }

        for row in rows {
            if let command = row["command"] as? String {
                guard Operation(rawValue: command) != nil else { throw InputError.unknownCommand }
                if command == Operation.advance.rawValue {
                    guard Set(row.keys) == ["command", "milliseconds"],
                        let amount = row["milliseconds"] as? Int, (1...86_400_000).contains(amount)
                    else { throw InputError.invalidInput }
                    continue
                }
                guard row.keys.allSatisfy(["command", "expect"].contains) else {
                    throw InputError.invalidInput
                }
                if let value = row["expect"] {
                    let keys = [
                        "error", "mode", "appearance", "pointSize", "atPassage", "hasBookmark",
                        "offlineReady", "edition",
                        "pinned", "check", "update", "automaticUpdates", "checkDue", "downloads", "atLimit",
                    ]
                    guard let fields = value as? [String: Any], !fields.isEmpty,
                        fields.keys.allSatisfy(keys.contains),
                        !fields.values.contains(where: { $0 is NSNull })
                    else { throw InputError.invalidInput }
                    if let count = fields["downloads"] as? Int, !(0...256).contains(count) {
                        throw InputError.invalidInput
                    }
                    if let size = fields["pointSize"] as? Int, !(13...38).contains(size) {
                        throw InputError.invalidInput
                    }
                }
            } else {
                guard Set(row.keys) == ["wait", "timeoutMS"], row["wait"] is String,
                    let timeout = row["timeoutMS"] as? Int, (1...30_000).contains(timeout)
                else { throw InputError.invalidInput }
            }
        }
        let scenario = try JSONDecoder().decode(Self.self, from: data)
        guard !(object["scope"] is NSNull) else { throw InputError.invalidInput }
        return scenario
    }

    static var schema: [String: Any] {
        let command: [String: Any] = [
            "type": "object", "required": ["command"], "additionalProperties": false,
            "properties": [
                "command": ["enum": Operation.allCases.filter { $0 != .advance }.map(\.rawValue)],
                "expect": [
                    "type": "object", "additionalProperties": false, "minProperties": 1,
                    "properties": [
                        "error": ["enum": ReadingError.allCases.map(\.rawValue)],
                        "mode": ["enum": ["reader", "original"]],
                        "appearance": ["enum": Appearance.allCases.map(\.rawValue)],
                        "pointSize": ["type": "integer", "minimum": 13, "maximum": 38],
                        "atPassage": ["type": "boolean"],
                        "hasBookmark": ["type": "boolean"],
                        "offlineReady": ["type": "boolean"],
                        "pinned": ["type": "boolean"],
                        "automaticUpdates": ["type": "boolean"],
                        "checkDue": ["type": "boolean"],
                        "downloads": ["type": "integer", "minimum": 0, "maximum": 256],
                        "atLimit": ["type": "boolean"],
                        "edition": ["enum": LinkState.Edition.allCases.map(\.rawValue)],
                        "check": ["enum": LinkState.Check.allCases.map(\.rawValue)],
                        "update": ["enum": LinkState.Update.allCases.map(\.rawValue)],
                    ],
                ],
            ],
        ]
        let advance: [String: Any] = [
            "type": "object", "required": ["command", "milliseconds"], "additionalProperties": false,
            "properties": [
                "command": ["const": Operation.advance.rawValue],
                "milliseconds": ["type": "integer", "minimum": 1, "maximum": 86_400_000],
            ],
        ]
        let wait: [String: Any] = [
            "type": "object", "required": ["wait", "timeoutMS"], "additionalProperties": false,
            "properties": [
                "wait": ["enum": State.allCases.map(\.rawValue)],
                "timeoutMS": ["type": "integer", "minimum": 1, "maximum": 30_000],
            ],
        ]
        return [
            "$schema": "https://json-schema.org/draft/2020-12/schema",
            "type": "object", "required": ["version", "steps"], "additionalProperties": false,
            "properties": [
                "version": ["const": 1],
                "scope": ["enum": ["ordinary", "protected"]],
                "steps": [
                    "type": "array", "minItems": 1, "maxItems": 256,
                    "items": ["oneOf": [command, wait, advance]],
                ],
            ],
        ]
    }
}
