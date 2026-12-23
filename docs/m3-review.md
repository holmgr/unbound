# M3 linked storage and refresh review

An independent reviewer inspected the handoff, implementation, tests and cumulative changes from `23124fe` to `12854b9`. This was a code review. The reproductions and validation below were run separately.

## R1 · Concurrent first opens

**High, addressed in `24e676c`, `5063cbd`, `66dd3df`, `58d730b`, `898e477` and `3e073de`.** The first download had no source reservation until publication. A second store could fetch a conflicting response or recreate a forgotten link. Bind concurrent requests to the first successful registration. A second reader can reuse an eligible copy, must revalidate a no-cache response, and must make its own request after no-store. Forgetting the source rejects the older approval. The tests exposed six late registration failures and twenty failures at dispatch. Three Thread Sanitizer runs of 34 tests passed after also fixing an overlapping 304 during the first page layout. Direct transfer commands still recheck a known publisher. Approved window opens retain offline access.

## R2 · Manual updates in another window

**High, addressed in `630d9d3`, `1c13253` and `c5c64a5`.** Selecting manual checks affected only the current store. The preference write now cancels the exact automatic reservation. Confirm the reservation before name resolution, connection, each GET and publication. Watch retirement of the policy file to interrupt an idle socket too. The tests reproduced ten commit failures, twenty-two dispatch failures and two stalled connections before the fixes. Each subsequent focused run passed alongside 20 driver checks. Three Thread Sanitizer runs of 35 tests passed. A reader’s explicit check survives switching to manual updates.

## R3 · Revocation during cleanup

**Addressed in `3be53b6`.** Locking a window immediately after metadata commit skipped removal. The first unlink error also abandoned later copies. A duplicate-revision test with a revoked protected grant and one immutable file exposed seven failures. The committed list of opaque body identifiers is now sufficient to finish every removal. An authorized window retries outstanding work. Fifty-six focused Swift tests and twenty driver tests passed. A subsequent [crash test](../TESTING.md) also checks the interval before commit.

## Follow-up through `58d730b`

The independent reviewer checked the changes after `12854b9` against R1–R3. The review confirmed the opt-out and cleanup changes and identified three remaining cases. Each failed in a local reproduction before the corresponding fix.

### R4 · Restricted reuse during a blocked policy write

**High, addressed in `73f642a`.** Holding the original reservation open for shared reading, making it read-only or making it immutable could defeat a stricter 304. A separate, authenticated terminal record can now survive an aborted catalog commit. Tests use an actual redirect and 304, including contention combined with a full catalog. The suite exposed 92 issues before the change. All 45 focused Swift tests and 20 driver checks passed afterward. A volume that cannot accept any write remains a separate physical test.

### R5 · Effective address after a failed no-cache update

**High, addressed in `a209ebd`.** Discarding the redirect destination when a stricter policy failed to commit broke matching on a subsequent withdrawal. Retain the previous effective address and clear the unusable validators. A later no-store for A removes A without disturbing B. Eight failed checks became 35 passing Swift tests and 20 driver checks.

### R6 · A foreground request waiting for a slot

**Medium, addressed in `8d9aabf`.** A queued opener could fetch a new copy after another store removed the download. Each explicit removal changes an opaque identifier in the same transaction. The waiting opener checks the recorded identifier before reserving a request. Tests block both slots, remove the download through a different store and release a slot. They require zero additional requests and confirm that a new decision can reconnect. The regression exposed 16 issues before the fix. All 47 focused Swift tests and 20 driver checks passed. The wider suite also exposed a separate test scheduling issue documented in [TESTING.md](../TESTING.md#bootstrap).

The same review of related callers led to three more reproductions. An older queued check could join a new check after removal. A manual request could reach its first destination or a redirect after the link was forgotten. An old online prompt could still send a request. Tests failed in both scopes before `79df555`, `92c5093` and `3fb29c3`. The corresponding focused runs passed 108, 153 and 95 Swift tests plus 20 driver checks each. Explicit requests after removal are still available. The characterization in `ba670ad` passed the same 41 Swift and 20 driver checks before and after `a706b53` combined identity and removal state in one catalog read.

## Follow-up through `a706b53`

A further independent code review confirmed the original R4–R6 paths and identified two related problems. The reviewer did not run the test suites.

### R7 · Saved update decisions

**Medium, addressed in `1fb79e7`.** Review a saved no-cache update, remove downloads in another store and select Later or accept at the saved page. An old prompt could still change the saved preference or download the PDF. Fourteen assertions exposed the issue. Capture the removal state with each revision choice. Recheck it when deferring, before requesting a fresh response and in the transaction changing the default. A fresh review can still restore the saved page. All 88 focused Swift tests and 20 driver checks passed.

### R8 · Interruption while recording a restriction

**High, addressed in `aa9e678`.** A lock or cancellation after authorizing a stricter policy could prevent both writes and unlink the checking file. The old catalog still referenced it, breaking the entire library listing and recovery. Prepare the sealed decision before the authorization boundary. After revocation, the only fallback available to this operation creates that exact restriction without further decryption. Cancellation immediately after authorization and with a shared lock before the fallback exposed eight missing files and eight unreadable entries. Recovery, the listing and refusal of the old body now pass for both directives in both libraries. All 118 focused Swift tests and 20 driver checks passed.
