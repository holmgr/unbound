# Roadmap #62 · Adopt the library-first Mac plan

## 1 January 2027 · Product decision and one-time fresh start

The owner adopted the [revised plan](../library-first-plan.md) from `2dcb93f` and accepted a pre-release compatibility break. This supersedes direct opening, ongoing reference support, separate Private entry and the proposal to migrate old catalogs. The smaller scope avoids maintaining two ways to read or a conversion engine. The cost is reimporting wanted originals and starting without earlier positions, links, per-document settings or Private setup. Use distinct new stores, restoration identifiers and protected keys. Leave all prior data untouched.

The three independent planning reviews covered interaction, data safety and delivery before the fresh-start decision. Their [findings](../library-first-plan.md#independent-review-of-this-revision) informed the adopted plan. They do not clear [storage review #79](https://github.com/holmgr/unbound/issues/79) or candidate review.

### GitHub and verification

- Updated [#62](https://github.com/holmgr/unbound/issues/62) and affected scope, acceptance and dependency descriptions. Created [#135](https://github.com/holmgr/unbound/issues/135) under #66 for integration. Verified its model and effort labels. Retired [#91](https://github.com/holmgr/unbound/issues/91) as not planned and removed its blockers from #94, #105 and #107.
- Read back edited issues and compared the native blocked-by lists for all 64 open issues using the GitHub issues API. The 101 edges matched the intended graph. A recursive dependency walk found no cycles. The release requires #22, the #38 baseline and #135. The latter requires #83, #92, #94 and #96. Deferred features are outside this chain.
- Local application baseline `2dcb93f` on this worktree. `scripts/test` passed the Debug build, 21 Python controls, 1,006 Swift tests and 26 driver contracts. See `.build/adopt-library-standard.log`. The branch predates the follow-up validation changes on main through `66113b4`. No app sources changed. The first link check caught a missing evidence file and the historical Saved PDFs anchor. Restored the anchor and added this record. `python3 scripts/check-markdown.py` passed with 725 links in 74 files and `python3 Tests/Checks/markdown.py` passed four tests.
- No prototype, store, migration, installation or personal-data operation ran. Release [#63](https://github.com/holmgr/unbound/issues/63) remains on hold. The new journeys, signed and hardware checks, performance, human review and full candidate verification remain pending. Start with #72, #74 and #75.
