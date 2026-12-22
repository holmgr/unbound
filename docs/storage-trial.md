# M0 storage trial

This is a reversible experiment. The schema and format remain subject to independent review before production use.

## Permissions and bytes

The store binds each transfer to one window permit, checks the scope and limits in-flight writers to four per store. A private window has its own authorization generation. Other successfully authenticated windows may read the same persistent library. Transient receipts belong to the originating operation. Never route a no-store response through the disk writer.

The storage worker calls [CryptoKit authenticated sealing](https://developer.apple.com/documentation/cryptokit/aes/gcm/seal(_:using:nonce:authenticating:)) without supplying a nonce. The authenticated context includes a format version, role, opaque UUID and chunk index or final count. Store length-prefixed combined records, with a final sealed digest. Test missing tails, wrong roles, wrong objects and interrupted transfers. Keep receipt digests and recovery payloads inside encrypted metadata. No document text, original name or source URL belongs in a path. Newly generated identifiers separate every attempt.

A single aggregate seal would require the whole transfer before writing. A URLSession download task could create a plaintext temporary file. The trial instead seals each bounded chunk before a file write, and rejects oversized transfers. Work on one chunk may finish after lock. The permit lock is never held across a file operation. Unsealed edits must never be acknowledged after revocation.

## Installation and recovery

Create files exclusively in a scope-specific directory with mode 0600. Flush completed stages to the target volume. Verify the digest and first and last pages through PDFKit. Rename without replacement, synchronize the directory, and read the installed file back before advancing any pointer. This extra read catches changes during asynchronous PDF validation. It trades latency for a check that a future offline open can read exactly the validated bytes.

Use the system SQLite library with [WAL](https://www.sqlite.org/wal.html), synchronous FULL, [fullfsync](https://www.sqlite.org/pragma.html#pragma_fullfsync), memory-only temporary tables and short transactions on the store executor. Bind encrypted payloads before SQLite sees protected content. Transactions check authority at entry, before commit and before returning. A durable commit can complete after the last precommit check, while a locked window receives no acknowledgment. Reject unknown schema versions and foreign files. SQLite's NOFOLLOW rejects the macOS /var alias, so resolve the prepared parent directory and keep the final database path protected against links.

## Evidence still required

The unit checks cover corruption, size limits, revocation, application-level rollback, exclusive promotion and record encryption. Pending checks include the coordinated catalog pointer and recovery logic, a real protected transfer, Keychain access with user presence, large-body memory, real process termination during installation, storage pressure and migration. Client code must treat an orphan as unavailable, discard only unreferenced app-owned files after successful authorized recovery and retain personal state when permitted bodies disappear.
