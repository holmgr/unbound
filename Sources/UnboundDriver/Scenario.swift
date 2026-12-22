import Foundation
import UnboundCore

enum InputError: String, Error {
    case invalidInput, unsupportedVersion, unknownCommand, unknownScenario, profileFailure
}

enum Operation: String, CaseIterable, Codable {
    case read, copy, inspect, close, lock, unlock, cancelUnlock, openManual, openInvalid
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
        let expect: Expectation?
        let wait: State?
        let timeoutMS: Int?
    }

    struct Expectation: Codable {
        let error: String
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
                guard row.keys.allSatisfy(["command", "expect"].contains) else {
                    throw InputError.invalidInput
                }
                if let value = row["expect"] {
                    guard let fields = value as? [String: String], fields.count == 1,
                        let error = fields["error"], ReadingError(rawValue: error) != nil
                    else { throw InputError.invalidInput }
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
                "command": ["enum": Operation.allCases.map(\.rawValue)],
                "expect": [
                    "type": "object", "additionalProperties": false, "required": ["error"],
                    "properties": ["error": ["enum": ReadingError.allCases.map(\.rawValue)]],
                ],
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
                    "type": "array", "minItems": 1, "maxItems": 256, "items": ["oneOf": [command, wait]],
                ],
            ],
        ]
    }
}
