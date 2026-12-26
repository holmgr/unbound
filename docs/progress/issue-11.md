# Issue 11 · Local PDF survey

26 December 2026 · M1 reading quality · `c98c35b`, `00bf7c4`, `ef27893`

The [survey](../../TESTING.md#local-pdf-survey) measures the same inspection and page extraction paths as the reader. A separate PDFKit pass counts source characters independently, so a dropped line can change the coverage result. The development supervisor validates inputs, sends bytes over a pipe to each offline sandbox and accepts only one complete record. An isolated bundle identifier keeps this experiment separate from other lab modes that require network access.

- `scripts/test-swift -Xswiftc -warnings-as-errors --filter 'SourcePDFTests|DocumentPermissionTests'` passed 7 baseline tests. The new cases raised 17 issues before implementation. PDFKit dropped an added outline on serialization, so the test now writes its outline directly. All 10 tests passed with warning, block, coverage, link, outline and document permission checks.
- The initial supervisor checks failed on absent output, record validation and command support. `python3 Tests/Checks/measurements.py` passed all 14 checks including the signed Release sandbox with only the App Sandbox entitlement. Synthetic data exercised the default and reserved selections, diagnostic filtering, malformed records, timeout, failure and continued processing. No publisher PDFs were used.
- `scripts/verify app` passed Debug, test, raster and Release archive builds with nine archive controls. The locally signed archive passed the capability and test-exclusion checks. Log at `.build/issue11-app.log`.
- `scripts/verify core` failed during concurrent builds. The 97-test scene group took 308 seconds with five issues at `ScheduledChecksTests.swift:139`, `SavedLinkSceneTests.swift:72,103` and `PrivateReaderTests.swift:192,243`. The other 529 Swift tests passed. H01–H05 exactly matched the [original scores](../fixtures.md#held-out-evaluation). The driver and Python steps in this run were never reached. Log at `.build/issue11-core.log`.
- `scripts/test-swift --skip-build --filter 'scheduledChecksOnlyUseAFreshPrivateGrant|ordinarySceneSavedLinkDoesNotOfferAMissingPageTwice|privateReaderSurvivesTenSimulatedDeactivations'` passed all three affected scenes in 5.493 seconds. The cause of the earlier failures remains unconfirmed. Keep the integrated core rerun and hosted verification pending.

The change adds no app interaction. Hardware and visual checks are outside this tooling step. [Issue 12](https://github.com/holmgr/unbound-pages/issues/12) requires the owner to choose documents and assess reading fidelity.

26 December 2026 · [Integrated verification](issue-24.md#integrated-verification) passed the full core suite on `a0cf533` and the app lane on `8c88ded`. All three affected scenes and the signed survey controls passed in that full run.
