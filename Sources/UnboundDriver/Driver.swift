import Darwin
import Foundation
import UnboundCore
import UnboundFixtures

@main
@MainActor
enum Driver {
    static let scenarios = [
        "cold-restart", "lease-restart", "library-setup", "file-import", "linked-online", "linked-refresh",
        "linked-schedule",
        "linked-storage", "local-restart", "offline-version", "passage-history", "passage-resume",
        "policy-restart", "private-lock", "private-removal", "reader-smoke",
    ]

    static func main() async {
        do {
            try await dispatch(Array(CommandLine.arguments.dropFirst()))
        } catch {
            let code = error as? InputError ?? .invalidInput
            emit(["outcome": "failed", "error": code.rawValue, "step": 0])
            exit(2)
        }
    }

    static func dispatch(_ arguments: [String]) async throws {
        if arguments.first == "--cold-worker" { return try await ColdRestart.worker(arguments) }
        guard arguments.last == "--json" else { throw InputError.invalidInput }
        let args = Array(arguments.dropLast())
        if args == ["list"] {
            emit(["scenarios": scenarios, "commands": Operation.allCases.map(\.rawValue)])
            return
        }
        if args == ["schema"] {
            emit(["schema": Scenario.schema])
            return
        }
        guard args.first == "run", args.count == 2 || args.count == 4 else {
            throw InputError.invalidInput
        }
        let name = args[1]
        var seed: UInt64 = 1
        if args.count == 4 {
            guard args[2] == "--seed", let value = UInt64(args[3]) else { throw InputError.invalidInput }
            seed = value
        }

        let bytes: Data
        if name == "-" {
            bytes = FileHandle.standardInput.readData(ofLength: 65_537)
        } else {
            guard scenarios.contains(name),
                let url = Bundle.module.url(
                    forResource: name, withExtension: "json", subdirectory: "Scenarios")
            else { throw InputError.unknownScenario }
            bytes = try Data(contentsOf: url)
        }
        let scenario = try Scenario.decode(bytes)
        let failed = try await run(scenario, name: name, seed: seed)
        if failed { exit(1) }
    }

    static func run(_ scenario: Scenario, name: String, seed: UInt64) async throws -> Bool {
        let files = FileManager.default
        let profile = files.temporaryDirectory.appending(
            path: "unbound-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try files.createDirectory(
                at: profile, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch { throw InputError.profileFailure }
        reportProfileToContract(profile)
        let prompt = ScriptedAuth()
        let session = WindowSession(scope: scenario.scope ?? .ordinary, authenticator: prompt)
        let clock = FixtureWindowClock()
        let protection = WindowProtection(
            session: session, clock: clock, visible: { prompt.visible }, cover: {})
        var run = ScenarioRun(
            session: session, display: ReadingPresentation(session: session), prompt: prompt, clock: clock,
            protection: protection, profile: profile,
            links: LinkedScenario(profile: profile, session: session))
        let failure = await run.execute(scenario)
        defer { session.close() }
        do {
            try files.removeItem(at: profile)
        } catch { throw InputError.profileFailure }
        var result: [String: Any] = [
            "scenario": name, "seed": seed, "step": run.trace.count, "trace": run.trace,
            "outcome": failure == nil ? "passed" : "failed", "elapsedMS": run.elapsed,
            "state": run.state.rawValue,
        ]
        if let failure {
            var replay = "swift run unbound-driver run \(name) --seed \(seed) --json"
            if name == "-" {
                // Only canonical, allowlisted scenario values can enter a replay.
                let encoder = JSONEncoder()
                encoder.outputFormatting = .sortedKeys
                let input = String(decoding: try encoder.encode(scenario), as: UTF8.self)
                replay = "printf '%s' '\(input)' | " + replay
            }
            result["error"] = failure
            result["replay"] = replay
        }
        emit(result)
        return failure != nil
    }

    // Let the contract check this exact directory after exit. Only the inherited pipe receives
    // the parent identity and generated name, never a path or any scenario data.
    private static func reportProfileToContract(_ profile: URL) {
        guard let value = ProcessInfo.processInfo.environment["UNBOUND_DRIVER_PROFILE_FD"],
            let fd = Int32(value), fd > STDERR_FILENO
        else { return }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFIFO else { return }
        let pipe = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        // A disconnected observer must not terminate the driver before cleanup.
        guard fcntl(fd, F_SETNOSIGPIPE, 1) == 0,
            stat(profile.deletingLastPathComponent().path, &info) == 0
        else { return }
        let record = "\(info.st_dev):\(info.st_ino):\(profile.lastPathComponent)"
        try? pipe.write(contentsOf: Data(record.utf8))
    }

    static func emit(_ report: [String: Any]) {
        var object = report
        object["version"] = 1
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            exit(2)
        }
        FileHandle.standardOutput.write(data + Data([10]))
    }
}
