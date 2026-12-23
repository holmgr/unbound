# M3 linked storage and refresh review

An independent reviewer inspected the handoff, implementation, tests and cumulative changes from `23124fe` to `12854b9`. This was a code review. The reproductions and validation below were run separately.

## R1 · Concurrent first opens

**High, open.** The first download was associated with a source only at publication. Another store could remember the link in the meantime. An identical no-store or no-cache response could then be ignored, or a late download could recreate a forgotten link and its schedule. Exercise both orders with separate stores sharing a library, including the pause before dispatch.

## R2 · Manual updates in another window

**High, open.** Selecting manual checks stopped scheduled tasks in the current store only. A second store could still send or publish a check after the preference changed. Test during connection and after dispatch. Keep explicit reader requests independent.

## R3 · Revocation during cleanup

**Addressed in `3be53b6`.** Locking a window immediately after metadata commit skipped removal. The first unlink error also abandoned later copies. A duplicate-revision test with a revoked protected grant and one immutable file exposed seven failures. The committed list of opaque body identifiers is now sufficient to finish every removal. An authorized window retries outstanding work. Fifty-six focused Swift tests and twenty driver tests passed. A subsequent [crash test](../TESTING.md) also checks the interval before commit.
