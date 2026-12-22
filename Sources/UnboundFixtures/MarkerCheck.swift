import Foundation

/// Development-only scanner for a synthetic UUID. Never reports matched bytes or paths.
public struct MarkerCheck: Sendable {
    private let patterns: [Data]
    private let overlap: Int

    public init(_ marker: UUID) {
        var patterns = Set<Data>()
        for text in [marker.uuidString, marker.uuidString.lowercased()] {
            for encoding: String.Encoding in [.utf8, .utf16LittleEndian, .utf16BigEndian] {
                if let bytes = text.data(using: encoding) { patterns.insert(bytes) }
            }
            // Only compare complete base64 groups independent of surrounding bytes.
            for shift in 0...2 {
                let bytes = Data(text.utf8.dropFirst(shift))
                patterns.insert(bytes.prefix(bytes.count / 3 * 3).base64EncodedData())
            }
        }
        self.patterns = Array(patterns)
        overlap = max(0, (patterns.map(\.count).max() ?? 1) - 1)
    }

    public func detects(_ data: Data) -> Bool {
        patterns.contains { data.range(of: $0) != nil }
    }

    public func detectsFiles(in root: URL) throws -> Bool {
        let manager = FileManager.default
        guard try manager.attributesOfItem(atPath: root.path)[.type] as? FileAttributeType == .typeDirectory
        else { throw ScanError.unreadable }
        var directories = [root]
        while let current = directories.popLast() {
            try Task.checkCancellation()
            for item in try manager.contentsOfDirectory(at: current, includingPropertiesForKeys: nil) {
                if detects(Data(item.lastPathComponent.utf8)) { return true }
                let kind = try manager.attributesOfItem(atPath: item.path)[.type] as? FileAttributeType
                switch kind {
                case .typeDirectory: directories.append(item)
                case .typeRegular: if try detectsFile(item) { return true }
                case .typeSymbolicLink, .typeSocket, .typeCharacterSpecial, .typeBlockSpecial: continue
                default: throw ScanError.unreadable
                }
            }
        }
        return false
    }

    private func detectsFile(_ url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var window = Data()
        while let bytes = try handle.read(upToCount: 65_536), !bytes.isEmpty {
            try Task.checkCancellation()
            window.append(bytes)
            if detects(window) { return true }
            window = Data(window.suffix(overlap))
        }
        return false
    }

    private enum ScanError: Error { case unreadable }
}
