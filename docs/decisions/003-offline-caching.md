# 003 · Linked PDFs and offline eligibility

**Accepted.** Pinning protects eligible files from eviction. It cannot grant permission to reuse a restricted response.

### Identity, storage and privacy

- Give each document a stable ID independent of its URL, file path and revision. Track the user-entered source separately from the effective response URL. Protect sensitive query strings. Show a safe host label. Never record full URLs, document content or local paths in diagnostics.
- Start with user-supplied public HTTPS links. Validate destinations at every redirect, limit hops, reject insecure or private destinations and prevent credential forwarding. Keep authenticated sources out of scope. Use URLSession with normal TLS validation, bounded transfers and explicit timeouts. Never fetch embedded resources automatically.
- Treat a link as permission to contact its publisher for the stated refresh schedule. Explain this on linking. Offer manual-only mode. No analytics, uploads or checks of local documents. Use App Sandbox with user-selected access and outbound client networking.
- Store durable offline PDFs in sandboxed Application Support, with transactional metadata in SQLite or SwiftData. Keep rebuildable text, indexes and thumbnails separate, keyed by revision and engine version. Discarding derived data must still allow offline reading. Do not rely on URLCache for durable storage.
- Respect HTTP caching directives for originals and derived content. For no-store, avoid persistent copies and show online-only status. For no-cache, require validation before reuse. Honor must-revalidate when stale. Never promise offline access when policy requires a connection. Respect changed policy on refresh and partition or invalidate variants correctly.

### Refresh and activation

These defaults apply to ordinary and unlocked private sessions. The private window policy takes precedence. Suspend private checks while locked and re-evaluate after authorized resume.

| Event | Required behavior |
| --- | --- |
| First open | Fetch and validate the PDF. Mark offline ready only after durable storage succeeds and policy permits reuse. Offer retry if no usable copy exists. |
| Reopen | Display an eligible saved revision immediately. Check freshness separately. Offline status must never imply up to date. |
| Scheduled check | Check on open and roughly daily while running, subject to freshness, network cost and preferences. Use NSBackgroundActivityScheduler for best-effort work. Coalesce concurrent checks, back off after failures and catch up on next launch. |
| Conditional request | Send stored ETag via If-None-Match and Last-Modified via If-Modified-Since when available for the same representation. On 304, merge response metadata and update last verified time without reprocessing. If the matching body is missing, retry unconditionally. |
| Successful body | Stage only when permitted, enforce byte and resource limits, verify PDF structure and readability, then compare content with the latest stored revision. Identical bytes require no new revision, even when validators change or are absent. |
| Changed body | Save a permitted verified candidate separately. Offer **Later** and **View Update** without stealing focus. Keep the active revision stable until accepted. Remember deferred updates across relaunch. Associate validators with the exact revision checked. |
| Failure | For offline, timeout, 404, HTML, truncation, invalid PDF, cancellation or full disk, preserve the last permitted good copy and last successful verification time. Report the failed attempt separately. |
| Acceptance | Resolve anchors, apply decision 001, then retire old data under the retention policy. Never switch an active viewport without consent. |

Use immutable revision files. Finish staging on the target volume before atomically installing a file and committing its metadata pointer. Recover orphaned staging and missing bodies on launch. Reject late responses after removal or a newer refresh. Test termination between each step.

**Defaults** Download updates automatically on ordinary connections. Defer automatic transfers on expensive or constrained networks. Retain two prior revisions within a 2 GB adjustable budget. Evict rebuildable data and older unpinned revisions first. Protect pinned offline copies, open revisions and unresolved user work. If space is insufficient, explain the tradeoff and offer storage management. Distinguish removing a download from forgetting a link and deleting personal notes.

## Policy takes precedence over the refresh table

Apply [HTTP caching rules](https://www.rfc-editor.org/rfc/rfc9111) per representation. Compute current age and freshness from response headers and time. Recompute at pin, wake, open, acceptance and expiry. Show the deadline before pinning and update the status without waiting for a refresh.

| Response | Current reading | Reopen, rollback and storage |
| --- | --- | --- |
| Reuse allowed offline | Continue | Serve the permitted saved copy immediately. Label stale offline results with last verified time. |
| must-revalidate | Continue already displayed content | Show “Offline until [time]” while fresh. Once stale require successful validation before reuse. |
| no-cache | Continue the current validated view | May store privately under applicable policy. Require validation before every reuse. Show “Connection required”. |
| no-store | Current request only | Memory-only bounded rendering. No retained bytes, quoted anchors, indexes or thumbnails. Disable save, pin, offline history and export for this response. |

For a changed no-store response discard the body after the check. Offer to fetch and open online on explicit consent. Preserve the current older revision only under its own applicable policy. Never durably queue the restricted body. Suspend reuse of an older response invalidated by a newer policy. A 304 updates the matching stored response’s policy immediately. Purge impermissible retained material, including derived text. A response that cannot be reused is unavailable for new views even when an existing viewport can continue.

Keep user-entered link preferences and personal bookmarks separate from HTTP content. For restricted material persist only user-authored data and opaque location coordinates where allowed, no copied text. Private storage rules still apply. If a saved body becomes unavailable, preserve permissible personal state and offer reconnection. Track last attempt, source verification and displayed revision independently. Coalesce only eligible requests within the same authorization scope. Manual-only disables automatic checks. A user opening an online-only source explicitly may fetch it.

A `no-store` response can match an edition open in one window and differ from the edition open in another. Offer Later only to a reader with a different edition. A saved window without displayed bytes may still need an explicit online fetch to recover. When a pending change matches known editions, keep only their existing revision IDs with the offer. Clear the matches on the next response. A publisher pointer or timestamp alone cannot establish identity after withdrawal. Treat a legacy offer without match evidence as a possible change.

If a response withdraws the unchanged default, keep Check for Changes for another reusable edition. A different edition already limited to online use cannot check. Keep its explicit Open Online and Later choices. The default listing and a window already showing the matching bytes have no new edition to defer.

A repeat request may arrive after withdrawal removed the receipt. An authorized window in the same store can compare the current response with the PDF still on screen. Discard the result if that view changes or locks. Use the match only to suppress a duplicate offer. Never reuse the displayed bytes for reopening or record a new digest.

Before contacting the publisher, compare each displayed withdrawn edition against the permitted body and detached receipts for that document. Finish the reservation transaction first. Hash a view once under both grants and retain only matching revision IDs and weak evidence from that opening. Recheck each opening, grant and deadline in the writer. A 304 requires the same publisher body and conditions. A full response must match its own bytes. After mandatory validation and hashing, withdraw known copies without waiting for another window. Only if the writer finds no withdrawal target may it leave the transaction for a direct comparison, then check the attempt and targets again.

Two addresses or validators can permit identical bytes independently. Compare the length and digest of the affected copies with other permitted receipts before clearing them, including during journal replay. Use that evidence only to suppress a duplicate offer. Leave the independent copy's pin, policy, verification time and storage unchanged. A Library update badge describes the default revision. Absence of a badge does not remove a saved window's explicit online recovery.

A redirect may deliver a verified PDF under a restrictive policy before any receipt exists at the target. When there is no withdrawal target, compare that response’s length and digest with the document’s permitted editions. Retain only the matching revision IDs for the offer. Do not copy permission between addresses or change the independently permitted edition.

Journal additional confirmed revision IDs separately from the copies subject to withdrawal. Only the latter control the publisher, verification times, pinning and deletion. An earlier reader can apply the denial without the additional IDs. Discard invalid or oversized optional evidence without relaxing the withdrawal. A missing match leaves the explicit request available.
