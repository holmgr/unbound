import Darwin
import Foundation

// Disposable subprocess only. The caller supplies two synthetic editions through a pipe.
private enum Stop: Error { case invalid }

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

private func writePart(_ bytes: Data, to fd: Int32) throws {
    let count = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
    try require(count == bytes.count)
}

private func verify(_ fd: Int32, against bytes: Data) throws -> stat {
    var status = stat()
    try require(fstat(fd, &status) == 0 && status.st_mode & S_IFMT == S_IFREG)
    var copy = Data(count: bytes.count + 1)
    let count = copy.withUnsafeMutableBytes { pread(fd, $0.baseAddress, $0.count, 0) }
    try require(count == bytes.count && copy.prefix(count) == bytes)
    return status
}

@main
struct Probe {
    static func main() {
        do { print(try run()) } catch { print("failed") }
    }

    private static func run() throws -> String {
        try require(CommandLine.arguments.count == 2)
        let test = CommandLine.arguments[1]
        // Fail closed outside the runner's restrictive profile.
        try require(open("selected", O_RDONLY | O_DIRECTORY) < 0 && errno == EPERM)
        try require(open("selected/sibling", O_CREAT | O_EXCL | O_WRONLY, 0o600) < 0 && errno == EPERM)

        let editions = try [readEdition(), readEdition()]
        let displayed = editions[test == "current" ? 1 : 0]
        let source = try create("body")
        defer { close(source) }
        try writePart(displayed, to: source)
        _ = try verify(source, against: displayed)

        let fd = try create("stage")
        defer { close(fd) }
        var status = stat()
        try require(unlink("stage") == 0 && fstat(fd, &status) == 0 && status.st_nlink == 0)
        let split = displayed.count / 2
        try writePart(displayed.prefix(split), to: fd)
        try writePart(displayed.suffix(from: split), to: fd)
        _ = try verify(fd, against: displayed)

        print("publish")
        fflush(nil)
        try require(readLine() == "go")
        let path = test == "source" ? "body" : "selected/Copy.pdf"
        let flags = UInt32(CLONE_NOFOLLOW_ANY | CLONE_NOOWNERCOPY)
        guard fclonefileat(fd, AT_FDCWD, path, flags) == 0 else {
            switch errno {
            case EEXIST: return "collision"
            case ELOOP: return "link"
            case EPERM, EACCES: return "denied"
            default: throw Stop.invalid
            }
        }
        let output = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        try require(output >= 0)
        defer { close(output) }
        let checked = try verify(output, against: displayed)
        try require(
            lstat(path, &status) == 0 && checked.st_ino == status.st_ino && checked.st_dev == status.st_dev)
        return "verified"
    }
}
