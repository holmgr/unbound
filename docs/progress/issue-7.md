# M4 · Protect pending bookmarks during document changes

26 December 2026 · [Issue 7](https://github.com/holmgr/unbound-pages/issues/7). Started at `cc31140`, retaining both local bookmark commits. The panel and menu commands belong to issue 8.

## Decisions and regression evidence

- `a38b270` drains late bookmark edits at the same publication boundary as reading progress. Previously an open could erase the failed edit, and a new edit could enter during a revision commit. The first run failed with nine issues. The rerun passed 30 focused tests.
- `fed82d1` keeps the old document and requested destination on failure. Retry saves the captured edit and rechecks the request. A rollback asks for fresh consent. Discard explicitly gives up a failed edit. Quick additions on already remembered documents can continue during inspection. Eight failures preceded the repair, then 33 focused tests passed.
- `0bde9a2` and `7f675e9` verify close, quit and immediate private revocation and explain potential bookmark loss. A failed operation may have reached disk. The app cannot guarantee the edit was saved or lost.
- Review identified two earlier gaps. Failed registration after consent allowed quit without a warning and private lock could interrupt registration before sealing a notice. Nine failures preceded `db9852d`. It captures the original passage and prepares the private warning at consent. A separate two-window control revoked the writer immediately after commit. The other reader kept a stale row. `d0a4ed2` notifies authorized observers even then. The same test with a pending confirmation failed until `1143b41` reloaded changed rows on Back.

## Local verification

Used Xcode 27.3 (27C47), isolated synthetic files, injected authentication and loopback publishers.

- Through `1143b41`, the [bookmark lifecycle checks](../../TESTING.md#personal-bookmarks) passed 55 Swift tests and `swift run unbound-driver run bookmarks --json` passed 14 steps.
- `UNBOUND_ORDINARY_PREVIEWS=1 scripts/test-swift --skip-build --filter 'ordinarySceneSaveRecovery|readerClosing'` passed 10 tests. Reviewed ordinary interruption and retry layouts at 480 × 420 in Light and Dark. No private captures.
- Through `7f675e9`, `scripts/verify app` passed Debug, test products, raster, local archive and nine inspection checks. During concurrent builds, `scripts/verify core` reported four scene failures after 313 seconds in that suite. Other Swift suites passed. `scripts/test-swift --skip-build --filter 'ordinarySceneDownloadPressureOffersStorage|ordinarySceneOnlineUpdateTakesNoAction|ordinarySceneLinkUpdateRequiresNewConsent|privateReaderReopensOnlyAfterFreshAuthentication'` passed all four separately in 4.644 seconds. No deadlines changed.
- Full integrated core, app and ordinary UI results are tracked separately. Hosted CI, signed private behavior, manual alerts, keyboard focus and VoiceOver remain unverified here.

26 December 2026 · [Integrated verification](issue-24.md#integrated-verification) passed the full core suite on `a0cf533` and the app lane on `8c88ded`. All four earlier scene failures passed in that full run.
