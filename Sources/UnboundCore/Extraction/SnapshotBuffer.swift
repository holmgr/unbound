import Darwin
import Foundation

/// Fill a single fixed-size buffer on the owning worker. Large allocations
/// return to the kernel with the last Data reference, outside malloc's caches.
/// Only anonymous memory is mapped. No source or plaintext temporary file backs it.
struct SnapshotBuffer {
    enum Failure: Error, Equatable { case invalidSize, incomplete, allocation }
    private var storage: Data
    private(set) var count = 0

    init(count: Int) throws(Failure) {
        guard (0...SourcePDF.byteLimit).contains(count) else { throw .invalidSize }
        if count < 1024 * 1024 {
            storage = Data(count: count)
            return
        }
        guard let address = mmap(nil, count, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0),
            address != MAP_FAILED
        else { throw .allocation }
        storage = Data(bytesNoCopy: address, count: count, deallocator: .unmap)
    }

    mutating func append(_ bytes: UnsafeRawBufferPointer) throws(Failure) {
        guard bytes.count <= storage.count - count else { throw .invalidSize }
        guard !bytes.isEmpty else { return }
        storage.withUnsafeMutableBytes { region in
            UnsafeMutableRawBufferPointer(rebasing: region[count...]).copyMemory(from: bytes)
        }
        count += bytes.count
    }

    func finish() throws(Failure) -> Data {
        guard count == storage.count else { throw .incomplete }
        return storage
    }
}
