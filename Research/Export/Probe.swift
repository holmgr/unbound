import CryptoKit
import Darwin
import Foundation

// Disposable subprocess only. The caller supplies two synthetic editions through a pipe.
private enum Stop: String, Error {
    case invalid = "failed"
    case stopped, unconfirmed, short, full, collision, link, denied, mismatch, coordination
}

// Simulate a single operation. Only the harness can inject lifecycle events at the barriers.
private struct Request: Equatable {
    var window = 1
    var generation = 1
    var revision: Int
    var destination: String
}

private struct Authority {
    let request: Request
    let isPrivate: Bool
    var approved: Request?
    var published = false
    var locked = false
    var cancelled = false
    var eligible = true

    mutating func check(_ step: String) throws {
        guard isPrivate || step == "publish" else { return }
        print(step)
        fflush(nil)
        var live = request
        let refusal: Stop = published ? .unconfirmed : .stopped
        switch readLine() {
        case "go": break
        case "approve" where step == "review": approved = live
        case "lock": locked = true
        case "cancel": cancelled = true
        case "provider", "restricted": eligible = false
        case "reauthorized": live.generation += 1
        case "otherWindow": live.window += 1
        case "changedRevision": live.revision += 1
        case "redirected": live.destination = "other"
        default: throw Stop.invalid
        }
        guard !locked, !cancelled, eligible, live == request,
            !isPrivate || step == "selection" || approved == live
        else {
            throw refusal
        }
    }
}

private func require(_ condition: Bool) throws {
    guard condition else { throw Stop.invalid }
}

private func readEdition() throws -> Data {
    guard let line = readLine(), let pdf = Data(base64Encoded: line), (2...4096).contains(pdf.count)
    else { throw Stop.invalid }
    return pdf
}

private func create(_ name: String) throws -> Int32 {
    let fd = open(name, O_CREAT | O_EXCL | O_RDWR | O_CLOEXEC | O_NOFOLLOW_ANY, 0o600)
    try require(fd >= 0)
    return fd
}

private func writePart(_ bytes: Data, to fd: Int32, simulatedError: Int32? = nil) throws {
    let count =
        simulatedError == nil ? bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) } : -1
    if count < 0 {
        let error = simulatedError ?? errno
        if error == ENOSPC || error == EDQUOT { throw Stop.full }
        throw Stop.invalid
    }
    guard count == bytes.count else { throw Stop.short }
}

private func readBack(_ fd: Int32) throws -> (Data, stat) {
    var status = stat()
    try require(fstat(fd, &status) == 0 && status.st_mode & S_IFMT == S_IFREG)
    try require((1...8192).contains(status.st_size))
    var copy = Data(count: Int(status.st_size) + 1)
    let count = copy.withUnsafeMutableBytes { pread(fd, $0.baseAddress, $0.count, 0) }
    try require(count == status.st_size)
    return (copy.prefix(count), status)
}

private func openCopy(_ path: String) throws -> FileHandle {
    let output = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
    guard output >= 0 else { throw Stop.unconfirmed }
    return FileHandle(fileDescriptor: output, closeOnDealloc: true)
}

private func compare(_ file: FileHandle, against bytes: Data) throws -> stat {
    guard let (copy, status) = try? readBack(file.fileDescriptor), copy == bytes
    else { throw Stop.unconfirmed }
    return status
}

private func checkName(_ path: String, against checked: stat) throws {
    var status = stat()
    guard lstat(path, &status) == 0, checked.st_ino == status.st_ino, checked.st_dev == status.st_dev,
        checked.st_size == status.st_size,
        checked.st_ctimespec.tv_sec == status.st_ctimespec.tv_sec,
        checked.st_ctimespec.tv_nsec == status.st_ctimespec.tv_nsec
    else { throw Stop.unconfirmed }
}

private func prepare(_ source: Int32, revision: Int, key: SymmetricKey?) throws {
    let editions = try [readEdition(), readEdition()]
    let displayed = editions[revision]
    if let key {
        guard let sealed = try AES.GCM.seal(displayed, using: key).combined else { throw Stop.invalid }
        try writePart(sealed, to: source)
    } else {
        try writePart(displayed, to: source)
    }
}

@main
struct Probe {
    static func main() {
        do {
            print(try run())
        } catch let reason as Stop {
            print(reason.rawValue)
        } catch {
            print("failed")
        }
    }

    private static func run() throws -> String {
        try require(CommandLine.arguments.count == 2)
        let test = CommandLine.arguments[1]
        // Fail closed outside the runner's restrictive profile.
        try require(open("selected", O_RDONLY | O_DIRECTORY) < 0 && errno == EPERM)
        try require(open("selected/sibling", O_CREAT | O_EXCL | O_WRONLY, 0o600) < 0 && errno == EPERM)
        if test == "compare" || test == "compareDenied" {
            let path = "selected/Copy.pdf"
            let file = try openCopy(path)
            defer { try? file.close() }
            let checked = try compare(file, against: readEdition())
            print("compared")
            fflush(nil)
            try require(readLine() == "go")
            try checkName(path, against: checked)
            return "matches"
        }

        let request = Request(
            revision: ["current", "privateCurrent"].contains(test) ? 1 : 0,
            destination: test == "source" ? "body" : "selected/Copy.pdf")
        var authority = Authority(request: request, isPrivate: test.hasPrefix("private"))
        let key = authority.isPrivate ? SymmetricKey(size: .bits256) : nil
        let source = try create("body")
        defer { close(source) }
        try prepare(source, revision: request.revision, key: key)
        try authority.check("selection")
        try authority.check("review")
        try authority.check("openBody")
        let stored = try readBack(source).0
        let displayed: Data
        if let key {
            displayed = try AES.GCM.open(AES.GCM.SealedBox(combined: stored), using: key)
        } else {
            displayed = stored
        }
        try authority.check("opened")

        let fd = try create("stage")
        defer { close(fd) }
        var status = stat()
        try require(unlink("stage") == 0 && fstat(fd, &status) == 0 && status.st_nlink == 0)
        let split = displayed.count / 2
        try authority.check("firstWrite")
        try writePart(displayed.prefix(split), to: fd)
        try authority.check("firstWritten")
        if test == "privateLimit" {
            // Only this disposable child. Leave room for one byte of the second write.
            signal(SIGXFSZ, SIG_IGN)
            let size = rlim_t(split + 1)
            var limit = rlimit(rlim_cur: size, rlim_max: size)
            try require(setrlimit(RLIMIT_FSIZE, &limit) == 0)
        }
        try authority.check("secondWrite")
        var tail = displayed.suffix(from: split)
        if test == "privateCorrupt" { tail[tail.startIndex] ^= 1 }
        try writePart(tail, to: fd, simulatedError: test == "privateFull" ? ENOSPC : nil)
        try authority.check("secondWritten")
        try authority.check("verifyStage")
        guard try readBack(fd).0 == displayed else { throw Stop.mismatch }
        try authority.check("stageVerified")

        let url = URL(filePath: request.destination, directoryHint: .notDirectory).absoluteURL
        var error: NSError?
        var result: Result<(FileHandle, stat), Error>?
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &error) { selected in
            result = Result {
                guard url.absoluteString.utf8.elementsEqual(selected.absoluteString.utf8) else {
                    throw Stop.stopped
                }
                return try publish(fd, to: selected.path, bytes: displayed, authority: &authority)
            }
        }
        guard error == nil, let result else {
            throw authority.published ? Stop.unconfirmed : Stop.coordination
        }
        let (file, checked) = try result.get()
        defer { try? file.close() }
        try authority.check("complete")
        try checkName(url.path, against: checked)
        return "matches"
    }

    private static func publish(_ fd: Int32, to path: String, bytes: Data, authority: inout Authority) throws
        -> (FileHandle, stat)
    {
        let flags = UInt32(CLONE_NOFOLLOW_ANY | CLONE_NOOWNERCOPY)
        try authority.check("publish")
        guard fclonefileat(fd, AT_FDCWD, path, flags) == 0 else {
            switch errno {
            case EEXIST: throw Stop.collision
            case ELOOP: throw Stop.link
            case EPERM, EACCES: throw Stop.denied
            default: throw Stop.invalid
            }
        }
        authority.published = true
        // clone returns no descriptor. A swap before this open remains indistinguishable.
        let file = try openCopy(path)
        try authority.check("published")
        try authority.check("verifyCopy")
        let checked = try compare(file, against: bytes)
        try checkName(path, against: checked)
        try authority.check("copyVerified")
        return (file, checked)
    }
}
