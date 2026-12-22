# M0 storage trial

This is a reversible experiment. The schema and format remain subject to independent review before production use.

## Permissions and bytes

The store binds each transfer to one window permit, checks the scope and limits in-flight writers to four per store. A private window has its own authorization generation. Other successfully authenticated windows may read the same persistent library. Transient receipts belong to the originating operation. Never route a no-store response through the disk writer.

The storage worker calls [CryptoKit authenticated sealing](https://developer.apple.com/documentation/cryptokit/aes/gcm/seal(_:using:nonce:authenticating:)) without supplying a nonce. The authenticated context includes a format version, role, opaque UUID and chunk index or final count. Store length-prefixed combined records, with a final sealed digest. Test missing tails, wrong roles, wrong objects and interrupted transfers. Keep receipt digests and recovery payloads inside encrypted metadata. No document text, original name or source URL belongs in a path. Newly generated identifiers separate every attempt.

A single aggregate seal would require the whole transfer before writing. A URLSession download task could create a plaintext temporary file. The trial instead seals each bounded chunk before a file write, and rejects oversized transfers. Work on one chunk may finish after lock. The permit lock is never held across a file operation. Unsealed edits must never be acknowledged after revocation.

## Installation and recovery

Create files exclusively in a scope-specific directory with mode 0600. Flush completed stages to the target volume. Verify the digest and first and last pages through PDFKit. Rename without replacement, synchronize the directory, and read the installed file back before advancing any pointer. This extra read catches changes during asynchronous PDF validation. It trades latency for a check that a future offline open can read exactly the validated bytes.

Use the system SQLite library with [WAL](https://www.sqlite.org/wal.html), synchronous FULL, [fullfsync](https://www.sqlite.org/pragma.html#pragma_fullfsync), memory-only temporary tables and short transactions on the store executor. Bind encrypted payloads before SQLite sees protected content. Transactions check authority at entry, before commit and before returning. A durable commit can complete after the last precommit check, while a locked window receives no acknowledgment. Reject unknown schema versions and foreign files. SQLite's NOFOLLOW rejects the macOS /var alias, so resolve the prepared parent directory and keep the final database path protected against links.

### Policy changes during an open

A prepared view carries a permit, the immutable body identifier and the reuse deadline. Recheck the catalog after PDF extraction and before publication. A downgrade can otherwise admit a new view that started before the policy changed. An existing view can keep reading.

Enable and verify [SQLite secure_delete](https://www.sqlite.org/pragma.html#pragma_secure_delete) on each connection. A regression test recovered removed ordinary quotes from the catalog with default settings, then passed with this setting. Check the actual files after a restrictive response, not just decoded metadata. This covers the closed, regular SQLite catalog and journals in the test. It makes no claim about concurrent external readers, filesystem history, backups or physical erasure.

When a matching response loses storage permission, commit the restriction, remove quote and title data, replace redirected URL and validator state with an online-only record, and detach the body in the same transaction. The user-entered link survives. Then unlink the former body. A process killed between these steps leaves an unreferenced file, which the existing authenticated recovery pass can identify without a second deletion journal. A failed unlink reports an error and does not undo the committed restriction. A response with different bytes can leave a permitted earlier revision intact. See [policy-restart](../TESTING.md#development-driver) for forced termination before and after deletion.

Bind the first protected library key to the catalog in the same transaction that creates the schema. Every read and write opens an authenticated proof under that key before touching records. Without this check a second credential could populate a mixed-key catalog, preventing either session from completing recovery. Do not initialize a missing proof on an existing store. Pre-proof experiments are disposable. No production migration is implied.

## Interruption evidence and remaining work

Use a shared advisory directory lock across a transfer and catalog commit. Recovery takes the exclusive lock, authenticates the whole catalog first and removes only regular, unreferenced app-owned stages and bodies. It counts missing bodies and interrupted edits. A missing catalog alongside installed bodies requires investigation. Never infer that all such bodies can be discarded. An open reader can continue when the clock reaches the offline deadline. New views and pins must check the policy again.

The [sandboxed storage tests](../TESTING.md#sandboxed-storage-interruption) covered five cases with synthetic chunks, including a protected 100 MiB illustrated PDF in distinct processes. SIGKILL left one recoverable stage or orphan before the commit. The pinned record survived the committed case. No marker appeared in the inspected locations. The unit checks also cover corruption, size limits, revocation, transaction rollback, symlinks, active writers and record encryption. This tests abrupt process death on the local filesystem. The [network interruption trial](transport-trial.md) uses real data tasks with scripted loopback HTTP. Power failure, trusted HTTPS, Keychain access with user presence, peak memory, storage pressure and migration remain separate checks.

## Device authentication experiment

The [native adapter](../Sources/UnboundCore/Authorization/MacOwnerChallenge.swift) uses a fresh LocalAuthentication context for each unlock. Require [device owner authentication](https://developer.apple.com/documentation/localauthentication/lapolicy/deviceownerauthentication), retain macOS password fallback, and disable reuse of a recent screen unlock. On eligible setups the OS may also offer a paired watch. The app cannot choose on the user’s behalf. Reject hidden windows before and after the system prompt. Invalidate the context at completion and on cancellation. Require the same context to satisfy Keychain access without a second prompt. If it cannot, fail closed. Keep blocking Security calls on a separate serial executor.

Use [the data protection Keychain](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains) and the precise app identifier from the signed entitlements. Missing app identity prevents a prompt. Ad hoc verification does not establish access to a provisioned group. Use a nonsynchronizing, device-only generic password item with [user presence](https://developer.apple.com/documentation/localauthentication/accessing-keychain-items-with-face-id-or-touch-id). Require a 256-bit library key. Verify the encrypted catalog proof before allowing an unlock. Never ship a fallback password, store a second copy, or permit cross-profile access.

Setup requires explicit consent after explaining that every person who can authenticate this Mac account can open the library. Keychain loss, resetting device credentials or moving to a new device can make local private data inaccessible. Creating a replacement would leave existing material unreadable. Only a missing item after a successful prompt permits setup, and only while holding an exclusive lease on an empty private directory. Use add and read back, including after a duplicate insert. A failed operation does not authorize setup on a later unlock. Never overwrite a missing or damaged credential automatically.

The [isolated checks](../TESTING.md#device-authentication) cover the query, native access control object, cancellation, overlapping attempts and wrong or absent keys. Real device authentication and the signed storage boundary remain unverified.

## Window restoration and renewed file access

A restored SwiftUI scene may keep an opaque window UUID. Only an explicit retention choice allows Unbound to set it. Opening a temporary file clears the value. The active library maps a window to a document inside the same transaction as the committed position. Each mapping uses its own authenticated record context in protected storage. A window may resolve its own destination only with a current permit. The destination conveys no right to open the file or reuse publisher bytes.

This keeps locations, anchors and reading preferences out of SwiftUI scene state. An ordinary window may show a document title. Private windows still require neutral titles, an immediate cover and fresh authentication. A restored session and a new open may have different anchors. Per-document history alone could not distinguish the last document in a window across process launches. The stored order also prevents a late write for one PDF from taking over another PDF’s window. A remembered local open records its passive starting point during the final grant check, including when there has been no page turn.

File → Open and Finder use the newly selected grant. A matching standardized path and digest can restore a previously remembered PDF. Another copy remains independent. Locate PDF requires the exact current revision and refuses a path already in use by another record. Renewal rotates the access generation while keeping the document, revision and historical anchors. A pending open with the old generation then fails. A new revision needs its own review and consent.

[Reproduction commands](../TESTING.md#native-app) include ordinary in-process scene checks with a supplied restoration binding. The [driver](../TESTING.md#development-driver) also tests the library lookup in fresh processes. macOS decides which windows to restore. Its behavior on an actual installed app remains a separate check.

## Private window lifecycle

File → New Private Window (⇧⌘N) starts locked. File → Open in Private Window… retains a one-use request for the file picker under a random window ID. It contains no PDF or URL. The owning window must be key, visible and freshly authorized before selection. Discard unused requests at close. Nothing in scene restoration can repeat an outstanding selection. Private names stay inside the reader. SwiftUI can retain menu contents beyond the lifetime of a view, so private records never populate the app’s Open Recent menu.

[WindowProtection](../Sources/UnboundCore/Authorization/WindowProtection.swift) owns one window and one continuous-clock deadline per grant. Both background checks and the window reject requests at expiry, including when a timer is delayed. Only input routed to that window or a child can extend a live grant. The [local event monitor](https://developer.apple.com/documentation/appkit/nsevent/addlocalmonitorforevents(matching:handler:)) inspects the recipient without collecting input. A lock retires the grant before covering the window and releasing the PDF. A restored session always needs fresh authentication.

[AppKit wiring](../App/PrivateWindows.swift) observes [deactivation](https://developer.apple.com/documentation/appkit/nsapplication/willresignactivenotification), hiding, quitting, [user switching](https://developer.apple.com/documentation/appkit/nsworkspace/sessiondidresignactivenotification), [sleep](https://developer.apple.com/documentation/appkit/nsworkspace/willsleepnotification) and [display sleep](https://developer.apple.com/documentation/appkit/nsworkspace/screensdidsleepnotification). An additional distributed screen-lock signal is undocumented and untrusted. It can only request a lock. No wake or activation signal grants access. Minimize and Lock Now (⇧⌘L) apply to one window. Test actual timing, including system prompts, on each supported OS. There is no screenshot protection guarantee.

Hide content and title controls until the neutral gate mounts. Explicitly assigning an empty list of accessibility children left the next Unlock action unreachable even after setting it back to nil on macOS 27.3. Preserve [AppKit’s dynamic hierarchy](https://developer.apple.com/documentation/appkit/nsaccessibility-c.protocol/accessibilitychildren) and check through the window as well as the hosted view. Clearing the search model alone left text in its AppKit field. The private control now clears both native values and undo state during revocation or dismissal. [Scene checks](../TESTING.md#device-authentication) use noncapturing assertions.

## Interrupted position saves

The first authorized library check runs [recovery](../Sources/UnboundCore/Storage/Recovery.swift). A live transfer’s directory lease defers orphan collection. It does not suppress the notice check. An authenticated but malformed interruption marker is still corruption. Stop before removing any file.

A pending save writes a protected marker before replacing the saved position. Successful replacement and marker removal share one transaction. If a lock interrupts the queue before it reaches storage, a separate in-memory generation on that library records a possible interruption without any document data. That early warning lasts for this process only. An abrupt exit before the initial marker transaction cannot guarantee a notice. Only committed changes are reported as saved.

After unlock, [the notice](../Sources/UnboundCore/Storage/InterruptedSaves.swift) belongs to that authorization generation. Dismissal removes only the reviewed markers. Reject changed identities and recheck for newer interruptions after commit. A retry in another window may already have cleared a marker. If reading or writing fails, keep the last committed positions, leave unseen markers intact and offer another check. Direct local reading remains available.
