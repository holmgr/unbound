# 003 · Download, import and check for updates

**Accepted · Library-first revision, 1 January 2027.** A deliberate download saves a PDF through the same [import operation](001-document-lifecycle.md) as a local file. HTTP caching stays inside the transport. The imported copy enters ordinary Library. It has no pin, expiry, revalidation requirement or eviction budget. A changed response cannot withdraw independent imports.

1. **Import from URL.** Show ordinary Library and the address before contacting the publisher. Validate public HTTPS at every redirect. Reject credentials, controls, private addresses and insecure destinations. Use system TLS, bounded time, size and redirects, no automatic embedded loads and no credential forwarding. Keep sensitive addresses out of logs. Protect later private update transfers from the first byte per [002](002-private-storage.md).
2. **Commit a copy.** Download afresh on explicit request. Validate the PDF and report success only after durable import. Retain the approved address as an optional source, separately from transport details. Adding, editing, removing or viewing a source causes no network request. Removing it preserves the PDF and progress. Browsing, reopening and reading always work locally for a verified import.
3. **Check for Updates.** Only a reader request starts a check. No schedules or checks on launch. Compare a verified download with the current default. Unchanged bytes clear older offers. A changed PDF supersedes the pending offer. Update requires explicit acceptance. Later keeps one candidate for offline Review Update across restarts. A failure or cancellation preserves the current copy and existing offer.
4. **Commit an update.** Recheck authorization, source generation, operation, default and candidate in the transaction. Ignore stale responses after a newer check, deletion, edit, disconnect or lock. Follow 001 for acceptance, ambiguous passages and Restore Previous PDF. A late result cannot switch a viewport or restore a source.
5. **Start fresh.** Ignore all previous-build caches and links. Never open, promote or erase them. An original supplied again goes through a new import.

## Required proof

Use a controlled HTTPS publisher. Compare file and URL imports byte for byte after a cold offline relaunch. Check that removing the source affects only its updates. Defer B, restart offline and accept in one of two windows. Restore A with its own position. Repeat with a check returning A after B was offered, late lock, source edits, a failed transfer, invalid data, a login page and low disk. No unrequested publisher contact or silent switch.

The prior cache policy applied to the pre-transition reader. Retain its regression coverage while that path still ships in development. Remove its UI and scheduling with the old implementation in #135.
