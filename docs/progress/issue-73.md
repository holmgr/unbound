# Issue 73 · What a share host delivers

29 December 2026 · [P2](https://github.com/holmgr/unbound/issues/73) under [research](https://github.com/holmgr/unbound/issues/64) and the [roadmap](https://github.com/holmgr/unbound/issues/62) · base `d5630c8`

**Defer host support. Zero real hosts cleared.** The disposable Mac process measured delivery between two objects in one process. It cannot establish which actions appear, what Safari or another host sends, cross-process permissions, extension memory limits or operation while the containing app is closed. No signed host or extension ran. Keep the [ordinary inbox](https://github.com/holmgr/unbound/issues/84) blocked on P2 and its other prerequisite. No M4 gate changes.

On Mac, select one local file in the reader, downloading or exporting it first if necessary. Review a public HTTPS address separately in Open URL. A link, a file reference and a generated page are insufficient evidence of an original PDF. Keep Private in the unlocked app. No ordinary fallback. Mobile routes below are proposals.

## Isolated Mac measurements

Mac14,9 · arm64 · 32 GiB · macOS 27.3 (26C62) · Xcode 27.3 (27C47) · Swift 6.4.4 · macOS 27.3 SDK · `arm64-apple-macosx14.0` compiler target. No macOS 14 runtime or mobile run.

From the repository root, replay [the checks](../../Research/Sharing/run.py) against [the probe](../../Research/Sharing/Probe.swift) at `50f6762`.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -version
xcrun swiftc --version
xcrun --show-sdk-version
xcrun swift-format lint --strict Research/Sharing/Probe.swift
for trial in 1 2 3
do
    python3 Research/Sharing/run.py || exit 1
done
```

The runner compiles with one job, Swift 6 strict concurrency and warnings as errors in a temporary directory. Each case starts a fresh process with a ten-second outer limit. It builds synthetic one-page PDFs, registers own-process `NSItemProvider` representations, places them in `NSExtensionItem` attachments and invokes the chosen native load API. The URL uses a reserved invalid domain. No network request, pasteboard, live account, extension registration, reader launch or user document is involved.

**Passed** 22 cases in each of three serial runs. Each resident memory range is the minimum and maximum of three per-process `getrusage(RUSAGE_SELF).ru_maxrss` readings divided by 1,024. Each peak includes fixture generation, provider, receiver and any readback of the fixed synthetic source for integrity checks. These are observations on small inputs. They cannot set a safe extension budget.

`pdf` means `com.adobe.pdf`, `url` means `public.url` and `fileURL` means `public.file-url`. A comma separates representations on one provider. A slash separates providers. Bytes count what reached the PDF check or was discarded in the callback. URL review counts zero PDF bytes. Each case invoked one registered loader unless marked zero loads.

| Case | Advertised | Observation | Bytes | Peak RSS KiB |
| --- | --- | --- | ---: | ---: |
| copy | pdf | Temporary file, different file identity, equal bytes | 8,192 | 6,912–6,944 |
| in-place | pdf | In-place flag true, same file identity, equal bytes | 8,192 | 6,720–6,768 |
| fallback | pdf | Requested in place, flag false, different file identity, equal bytes | 8,192 | 7,024–7,072 |
| file-limit | pdf | Temporary copy at limit, equal bytes | 262,144 | 8,768–9,040 |
| file-over | pdf | 1 MiB file, stopped at limit plus one | 262,145 | 11,360–12,432 |
| data | pdf | Equal bytes | 8,192 | 5,552–5,584 |
| data-limit | pdf | Equal bytes at limit | 262,144 | 6,912–7,168 |
| data-over | pdf | Full 1 MiB delivered before rejection | 1,048,576 | 10,768–10,800 |
| data-as-file | pdf | Same 1 MiB data offer requested as a file, stopped early | 262,145 | 14,752–15,776 |
| generated | pdf | New one-page PDF with changed width, equal length, different bytes | 8,192 | 5,600–5,648 |
| malformed | pdf | HTML rejected | 6 | 4,624–4,640 |
| link | url | HTTPS review only, even with a PDF suffix | 0 | 4,624–4,656 |
| disguised-file | url | Local address rejected as a web link | 0 | 4,624–4,640 |
| file-url | fileURL | Select in app, zero loads | 0 | 4,416–4,448 |
| unknown | other | Unrecognized type withheld, zero loads | 0 | 4,400–4,416 |
| alternatives | url,pdf | Only the PDF loaded, equal bytes | 8,192 | 5,552–5,664 |
| multiple | pdf/pdf | Two attachments on one item, zero loads | 0 | 4,400–4,416 |
| split | pdf/pdf | Two items with one attachment each, zero loads | 0 | 4,416–4,432 |
| cancel | pdf | Cancel reached provider, late reply attempted, item unavailable | 0 | 6,128–6,144 |
| late | pdf | Receiver withdrew interest, successful late delivery discarded | 8,192 | 4,544–4,576 |
| provider-error | pdf | Injected permission denial, item unavailable | 0 | 9,472–9,488 |
| vanished | pdf | Synthetic file removed between registration and load, item unavailable | 0 | 6,448–6,464 |

### Interpretation and checks

- **File lifetime.** Compare device and inode inside the callback, then compare received bytes directly with the control. Read [temporary copies](https://developer.apple.com/documentation/foundation/nsitemprovider/loadfilerepresentation%28fortypeidentifier%3Acompletionhandler%3A%29) before returning. Use `NSFileCoordinator` for both outcomes of [an in-place request](https://developer.apple.com/documentation/foundation/nsitemprovider/loadinplacefilerepresentation%28fortypeidentifier%3Acompletionhandler%3A%29). The probe retains no URL for later use. The in-place result on local synthetic files establishes no grant from a real File Provider.
- **Bounds.** A 256 KiB study limit and reads of at most 16 KiB allow one extra byte to detect overflow. [Data delivery](https://developer.apple.com/documentation/foundation/nsitemprovider/loaddatarepresentation%28fortypeidentifier%3Acompletionhandler%3A%29) materialized the entire offer. Even requesting a file bounds only receiver reads. The provider or system may stage the full payload first. Reject multiple providers before loading. Do not infer identity or safe resource use from the advertised type or length.
- **Cancellation.** The initial expectation of an 8,192-byte success after `Progress.cancel()` failed. Ten instrumented replays saw the provider attempt the reply and the consumer receive an error with no bytes. The final check requires that attempt and Foundation's `itemUnavailableError` (−1000). Permission denial and disappearance produced the same result. Preserve the local cancellation decision independently. A separate test revokes local interest without cancelling the provider and requires the successful late callback to be discarded.
- **Redaction.** The runner checks exact allowed fields, a positive numeric peak, clean stderr and successful exit. Synthetic names, a URL, an unknown type and an error with source metadata stay out of output. In a disposable copy, inject a marker on stdout for `copy` and stderr for `in-place` before the final print. Running `python3 run.py` there exited 1, named just those two failed cases, passed the other 20 and exposed no marker on either stream. System logs and real extension diagnostics remain unexamined.
- **Isolation.** The first three runs at `4f58d53` passed, but the runner inherited the shell environment. In a disposable copy, require an injected synthetic parent variable to be absent in the child and `HOME` to equal the temporary directory. All 22 checks failed this control before `50f6762` and passed afterwards. The compiler and probe now receive only temporary `HOME` and `TMPDIR`, a system search path and `DEVELOPER_DIR`. The table records the three subsequent runs. This is process isolation without an app sandbox.
- **Failure-first history.** Five file cases failed before `fe7c331`, thirteen representation and selection cases before `3e29984`, and the cancellation, late success and loss cases before `4f58d53`. Each group passed after implementation. The stricter error-code checks also failed against the generic failure result before being wired to the native callback. Strict Swift format and staged diff checks passed.

## Signed host matrix

**All cells pending. No row authorizes an extension action.** The gestures below are attempts for a future disposable test session. Record absent controls as unavailable. Keep each preview, download or system print sheet separate from the initiating host. Never credit a Finder or Files reshare to Safari, Mail or Messages.

### Mac

Repeat each row on macOS 14 and current macOS, with the disposable containing app both terminated and running. Record each OS and host build separately.

| Host and material | Gesture to try | Decision to test |
| --- | --- | --- |
| Signed fixture host | Select one fixture and invoke the system sharing picker, then try two and mixed items | Establish temporary, coordinated, data, URL and failure controls |
| Safari link | Control-click a link and choose Share, then separately use toolbar Share on the page | URL review only for a link |
| Safari inline PDF | Open inline, use browser Share and any PDF viewer Share separately | Original PDF only on exact match, URL goes to review |
| Safari generated page | Open HTML, try Share as PDF or Print → PDF sharing if offered | Label rendered output separately, otherwise export then select |
| Safari attachment | Trigger attachment download, try Share on the completed download | Verify attachment bytes, otherwise select the download |
| Finder single | Select one local PDF, use toolbar Share and contextual Share | Check file reference versus actual PDF bytes |
| Finder multiple | Select two PDFs, then PDF plus another type, choose Share | Omit action or request single selection before any load |
| Finder provider | Share a local then on-demand item from a controlled provider location | Test coordinated access, fallback copy, offline and revocation |
| Mail attachment | Control-click the attachment and try Share, then try its preview separately | Compare with attachment bytes, exclude message or preview substitutions |
| Messages attachment | Use contextual Share on the file bubble, then try preview Share | Compare with attachment bytes, exclude conversation links |

### iPhone and iPad

Use separate physical devices on the oldest supported and current iOS and iPadOS builds. Record actual deployment floors when selected. The [iOS 17 compiler trial](https://github.com/holmgr/unbound/issues/46) does not set a shipping floor. Repeat each gesture with the containing app terminated and running. Phone and tablet results must stand independently.

| Host and material | Gesture to try and decision to test | iPhone | iPad |
| --- | --- | --- | --- |
| Signed fixture host | Present the system share sheet for each control above, including split items | Pending | Pending |
| Safari link | Touch and hold a link → Share, then page Share separately. Review URL only | Pending | Pending |
| Safari inline PDF | Open the PDF → Share. Compare default and any explicit PDF option separately | Pending | Pending |
| Safari generated page | HTML → Share → Options → PDF if offered. Separate print-preview sharing. Label generated output | Pending | Pending |
| Safari attachment | Download, open Downloads and try Share. Check the actual sender and exact bytes | Pending | Pending |
| Files local | Touch and hold one on-device PDF → Share. Repeat from Quick Look | Pending | Pending |
| Files multiple | Select two PDFs, then mixed files → Share. Require zero implicit loads | Pending | Pending |
| Files provider | Select a controlled provider location and Share a resident then on-demand item. Repeat offline and revoked | Pending | Pending |
| Provider app | Use the provider's own Share and any Send a Copy option independently of Files. Test links separately | Pending | Pending |
| Mail attachment | Touch and hold attachment → Share, then open preview → Share. Check attachment identity | Pending | Pending |
| Messages attachment | Touch and hold the file, then open preview → Share. Distinguish files from conversation links | Pending | Pending |

### Trial procedure and decision record

1. Coordinate separate device time with [#22](https://github.com/holmgr/unbound/issues/22), yielding to M4. Use only a separately authorized disposable login, devices, signed fixture host, containing app and embedded extension. Verify each signature and capabilities in isolation. Keep all production targets, accounts, identifiers and entitlements untouched. No private content, communications to others or captures. Use preseeded synthetic attachments or leave that host pending.
2. Serve synthetic HTML, a link, inline PDF and attachment locally over controlled transport. Use the same known PDF for both response dispositions. Include a distinct equal-length PDF, invalid data, a file at the trial limit and one above it. Keep the origin isolated, disable request logging and avoid external requests. Use a fixture provider to hold, fail, revoke and complete late. Do not weaken trust or involve real credentials.
3. For each host, gesture, OS and app state, record extension visibility before loading. Count items and attachments and record ordered allowlisted types per provider. Confirm an ordinary destination before requesting one representation. Measure callback scope, in-place flag, coordinated access, byte count and exact equality to the known source. Validate the delivered PDF independently. Keep generated output separate even when it opens successfully.
4. Repeat cancellation before loading, during acquisition and before completion. Withdraw access or disconnect the fixture provider, return late data, interrupt the host or extension and retry. Check source integrity, temporary cleanup, bounded individual and aggregate work, honest error or cancellation and no stale success. Measure extension peak memory separately from the host with fresh processes under normal and pressured conditions. Record termination or missing measurements explicitly.
5. With the containing app closed, observe whether the extension appears, completes or cancels and returns control without needing the app. Reopen separately and inspect only the disposable result. Repeat with it running. A completed host request proves no durable import. Queue, recovery and acknowledgment belong to [#84](https://github.com/holmgr/unbound/issues/84). Apple's [extension lifecycle](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/ExtensionOverview.html) explains why this needs a separate process trial.

Append one sanitized record per attempt with date, revision, device class, OS and host builds, gesture, fixture code, app state, visibility, item and attachment counts, ordered type categories, requested API, actual representation, byte count, equality, validity, peak memory and units, cancellation or loss point, host completion, cleanup, retry, disposition and remaining gaps. Never retain document titles, paths, addresses, payloads, credentials, raw errors or screenshots.

**Next decision.** Admit only a demonstrated single-file host and gesture to subsequent ordinary trials on [Mac](https://github.com/holmgr/unbound/issues/99) or [mobile](https://github.com/holmgr/unbound/issues/101). Route an eligible link to explicit review without fetching. Keep generated output clearly separate. For missing, ambiguous, unbounded or unsafe delivery, omit the action and direct the reader to in-app selection. [Private Mac](https://github.com/holmgr/unbound/issues/100) and [Private mobile](https://github.com/holmgr/unbound/issues/102) require independent authorization and protection evidence under [decision 002](../decisions/002-private-storage.md). No synthetic result clears a host, platform or private path.

## Repository verification

29 December 2026 · P2 · `d5630c8` through `50f6762` · no change to Mac release evidence

- **Failed first run.** `taskpolicy -b nice -n 15 scripts/test` built Debug and the driver. All 435 core and four scene tests passed. The 153 rendering tests reported two assertions in [LocalReviewTests.swift](../../Tests/UnboundRenderingTests/LocalReviewTests.swift), lines 226 and 228, after an uncoordinated rewrite. The suite exited 1 before driver replay. This run began at `4f58d53` with draft evidence. Only the standalone runner environment and this document changed during the run.
- **Passed in isolation.** `taskpolicy -b nice -n 15 scripts/test-swift --skip-build --filter localReviewOnReturnChecksAnUncoordinatedEditAndPreservesDeferral` passed one test. [Issue 41](issue-41.md#intermediate-schedule-at-3a97d0e) records earlier failures at line 226. The cause here is unconfirmed. Keep the failed observation visible to the M4 investigation.
- **Scope check.** `git diff --exit-code d5630c8 -- App Config Unbound.xcodeproj Package.swift Sources Tests UITests scripts .github` passed. The probe has no target membership. No production code, project settings, credentials, entitlements, shared guides or CI changed.
- **Passed full control at `50f6762`.** The same `taskpolicy -b nice -n 15 scripts/test` passed 435 core, 153 rendering and four scene tests (592 total), plus driver discovery and replay. No assertion, selection or deadline changed. The successful control does not explain the earlier failure.
- **Passed final checks.** Replaying `python3 Research/Sharing/run.py` from only the two committed research files in a fresh temporary directory passed 22 cases and left no artifacts there. The injected output control passed again. `xcrun swift-format lint --strict Research/Sharing/Probe.swift`, `python3 scripts/check-markdown.py` (368 local links), `python3 Tests/Checks/markdown.py` (four checks) and `git diff --cached --check` passed. Self-review matched case identifiers, type sets and byte counts to all 22 evidence rows.
- **Pending.** No hosted CI or real host claim. Keep #73 open until the signed matrix can be run with dedicated devices and a disposable login. No extension was installed or activated.

## Independent review corrections

29 December 2026 · P2 · review of `d5630c8..5c44679` · corrections through `ffe73e8` · same Mac and toolchain

**Defer remains the decision.** The independent reviewer inspected the earlier source without executing it. The controls below are local follow-up by the implementer. They supersede the scope of the earlier item, URL and cancellation claims. The 22-case memory table describes only the original revision.

### Item boundaries and URLs

- **Item counts.** The earlier `multiple` and `split` summaries did not prove distinct item structures. On a disposable copy of `5c44679`, both reported two PDF providers identically. Adding a text-only second item beside one PDF still loaded 8,192 bytes once. With counts instrumented but the old flattened selection intact, both `text-companion` and `empty-first` failed the zero-load assertion.
- **Correction at `ce2d036`.** Require exactly one item with one attachment before loading. Record the item count and the ordered attachment counts, including zeros. In type summaries a vertical bar separates items, a slash separates attachments, a comma separates alternative representations and a dash represents an empty group. Two PDFs on one item, two separate PDF items, a PDF beside a text attachment, a link and PDF on separate items, a text-only companion and an empty first item all made zero loads. A single attachment offering both a link and PDF still loaded the PDF once.
- **URL eligibility.** Retract any implication that the earlier `link` result reached publisher review or was eligible to open. Only a scheme and host were observed. The new `unvalidatedCandidate` expectation failed before `887b9e3` and passed afterwards. A separate disposable Swift main passed the same synthetic address to the unchanged [PublisherURL initializer](../../Sources/UnboundCore/Refresh/PublisherURL.swift). Compiled with `xcrun swiftc -j 1 -package-name Unbound -swift-version 6 -strict-concurrency=complete -warnings-as-errors` and the probe's target and temporary cache, it required `LinkFailure.nonpublic`. The reserved `.invalid` suffix was rejected locally with no DNS, transport or PDF acquisition.

### Withdrawal and publication

The old cancellation observation applies only to a delayed data provider before inspection. On `5c44679`, forcing withdrawal before the URL, temporary, in-place and fallback callbacks still produced their usual results. Withdrawing just after data inspection also allowed a result. The entry and inspection checks initially failed, as did all 16 checks for withdrawal before publishing a result after a load. Eight further publication controls caught early returns for offers rejected without a load.

At `c8aa71c`, one lock serializes receiver withdrawal with the final decision and result write. The new controls inject local withdrawal at deterministic boundaries. Only the original `cancel` case exercises native `Progress.cancel()`. These controls do not establish OS grant revocation or cancellation of a remote provider.

| Boundary | Cases | Required observation |
| --- | ---: | --- |
| Callback entry | 5 | Discard the temporary, in-place, fallback, data and URL deliveries. The data callback already holds 8,192 bytes. |
| During inspection | 5 | Stop each 65,536-byte file after its first 16,384-byte chunk. Stop data after PDF inspection before equality comparison. Stop URL inspection between scheme and host checks. |
| Just before publication | 24 | Suppress ordinary results, rejections and errors, including the eight zero-load paths. Zero here suppresses the byte count in the report. The provider may already have delivered data. |

In a disposable copy, removing the per-chunk check and bypassing the final decision made all three file inspection controls and all 24 publication controls fail. The other 33 passed. The two original withdrawal cases already stop at callback entry.

### Replay and limitations

Run `python3 Research/Sharing/run.py` from the root for 26 base cases and 34 withdrawal controls. `ffe73e8` adds fixed failure categories while keeping raw diagnostics suppressed. Injecting unexpected stdout, stderr, a nonzero exit and a zero memory peak in a disposable copy failed those four cases without disclosing either marker. The other 56 passed.

- **Two unresolved observations.** During the item correction a run failed `in-place` before reason codes existed. Fifteen isolated pairs of in-place and fallback checks and the next full 26-case control passed. At `ffe73e8`, two clean 60-case runs passed. The third failed `fallback-publication` with category `process` (nonzero child status). The cause and any relationship between these observations are unknown.
- **Diagnostic controls.** Repeating in-place and fallback with and without publication withdrawal passed 500 focused child runs. Six groups using a single build passed all 360 checks. These controls do not erase either earlier failure. No assertion, limit or timeout was relaxed.
- **Final local pass.** `python3 Research/Sharing/run.py` passed 60 cases. `xcrun swift-format lint --strict Research/Sharing/Probe.swift`, `python3 scripts/check-markdown.py` (369 local links), `python3 Tests/Checks/markdown.py` (four checks), `git diff --cached --check` and `git diff --check 5c44679` passed. The previous evidence is unchanged.
- **Still pending.** No real host, extension, grant, closed-app delivery, device, memory budget or Private route is cleared. Actual provider loss and revocation, hardware authentication, protected recovery and durable delivery still need separate evidence. The integration owner will run the repository suite separately. The earlier standard results predate these corrections.

## Callback success and withdrawal

29 December 2026 · P2 · re-review of `c3805e0` · correction at `f9b6c4b` · same Mac and toolchain

**Correction.** The previous withdrawal results alone did not establish that a provider returned a URL. In a disposable copy of `c3805e0`, the file and link providers returned a permission error. The callbacks required a missing URL and a nonnil error. Seven positive checks still passed incorrectly. These were `copy-entry`, `in-place-entry`, `fallback-entry`, `link-entry`, `link-inspection`, `copy-publication` and `link-publication`.

The probe now records value and error presence before checking withdrawal. The runner requires `callback=success` for a value alone, `error` for an error alone and `none` for zero loads. Both or neither in a callback yield `invalid`, which no case accepts. A successful callback alone does not establish readability, in-place access, link eligibility or durable transfer.

- **Failure first.** The new field checks initially failed all 72 cases. Recording the field alone still failed five denial checks. The receiver now stops on a missing or errored URL before inspection. Twelve denial controls pair temporary, in-place, fallback and link requests with each of the three withdrawal points. Entry and publication discard the result while retaining `callback=error`. With withdrawal set for inspection, denial returns unavailable before reaching that point.
- **Clean replay.** `python3 Research/Sharing/run.py` passed all 72 cases from the two committed files in a fresh temporary directory. There were 39 successful callbacks, 17 errors and 16 cases without callbacks. No synthetic marker appeared in output and no artifacts remained.
- **Negative checks.** In a disposable copy, adding `deny` to the seven positive requests above without changing their expectations failed exactly those seven. The other 65 passed. Separately, substituting neither value nor error at link entry and both at link inspection failed exactly those two. The other 70 passed. Both runs exited 1 without disclosing the marker.
- **Scope unchanged.** The earlier intermittent `in-place` and `fallback-publication` failures remain unexplained. No real host, extension or Private path is cleared. Signed trials and actual revocation remain pending. The integration owner handles the repository suite separately.
- **Local checks.** `xcrun swift-format lint --strict Research/Sharing/Probe.swift`, `python3 scripts/check-markdown.py` (369 local links), `python3 Tests/Checks/markdown.py` (four checks), `git diff --cached --check` and `git diff --check c3805e0` passed. Prior evidence is unchanged.

## 1 January 2027 · P2 recheck after integrating main

**Defer every host.** The [signed trial procedure](#trial-procedure-and-decision-record) and gesture lists above remain the protocol. No disposable signed host and extension pair, dedicated login or authorized physical devices were supplied for this run. The available Mac ran only synthetic processes. No personal session trial, signing change, system share registration or network request. No production changes. Keep [#73](https://github.com/holmgr/unbound/issues/73) open and coordinate signed trials with [#22](https://github.com/holmgr/unbound/issues/22) after M4 priority work.

### Support decision by host

Each **pending** cell covers both app states (terminated and running) on the oldest supported and current OS. The Mac floor is 14. Mobile floors remain undecided. A dash means that host is outside the platform trial list. None of the proposed routes below are enabled by this research.

| Host and gesture | Mac | iPhone | iPad | What would qualify |
| --- | --- | --- | --- | --- |
| Signed fixture picker | Pending | Pending | Pending | Establish controls for copied and in-place files, data, links, cancellation and loss |
| Safari link or page address | Pending | Pending | Pending | URL review only after validation, never count a link as a saved PDF |
| Safari inline viewer | Pending | Pending | Pending | Exact source PDF or separate URL review |
| Safari rendered page or print sheet | Pending | Pending | Pending | Identify generated output explicitly, otherwise export and select |
| Safari attachment | Pending | Pending | Pending | Match the downloaded bytes or select the download in-app |
| Finder single and provider files | Pending | — | — | Read and match a coordinated file or temporary copy, otherwise select in-app |
| Finder multiple or mixed | Pending | — | — | Omit the action or ask for one file before any load |
| Files local and provider files | — | Pending | Pending | Verify local and on-demand delivery independently of previews |
| Files multiple or mixed | — | Pending | Pending | Omit the action or request one file before any load |
| Provider app | — | Pending | Pending | Verify Send a Copy separately from link sharing |
| Mail attachment | Pending | Pending | Pending | Match attachment bytes and distinguish preview output |
| Messages attachment | Pending | Pending | Pending | Match attachment bytes and exclude conversation links |

For every pending cell, action visibility, advertised types, byte identity, size, extension peak memory, cancellation, provider loss, retry and completion with the app closed are **unmeasured**. No mobile SDK or same-process measurement substitutes for these observations. Use in-app selection for an actual local PDF. Keep Private in the unlocked reader.

### Coordinated replay

Integrated `5a2e4ae` into `18060ff` at `8d03a24`. On the same arm64 Mac, macOS 27.3 (26C62), Xcode 27.3 (27C47), SDK 27.3, the baseline passed 800 fresh processes. A disposable Python wrapper repeated the existing four coordinated cases 200 times through the original runner with a single build. At `6b021fc`, replay from the repository root with the same Xcode selection as above.

```sh
python3 Research/Sharing/test_runner.py
python3 Research/Sharing/run.py
python3 Research/Sharing/run.py --coordinated 200
xcrun swift-format lint --strict Research/Sharing/Probe.swift
```

All 72 default cases passed (39 success callbacks, 17 error callbacks, 16 no loads). All 800 focused processes passed. Each focused offer advertised one PDF on a single attachment in one item and invoked one loader. Peak RSS includes the provider and receiver together as in the original measurements.

| Focused case | Passed | Observation | Peak RSS KiB |
| --- | ---: | --- | ---: |
| in-place | 200 | In-place flag true, same file, identical 8,192 bytes | 6,832–6,960 |
| fallback | 200 | In-place flag false, different file, identical 8,192 bytes | 7,104–7,248 |
| in-place-publication | 200 | Successful callback, result suppressed | 6,864–6,976 |
| fallback-publication | 200 | Successful callback, result suppressed | 7,104–7,232 |

**Both historical failures remain unexplained.** Neither recurred. The old process status cannot distinguish a timeout, signal or source failure. Keep the four-second waits, ten-second child deadline and all expectations unchanged. The focused run is serial and does not retry failures. Each failed child remains a batch failure even when subsequent children succeed. A suppressed result carries no evidence of the opened flag, file identity or byte comparison.

The two runner tests first failed because the focused selector was missing. Both now pass, including simulated deadlines, signals, error statuses, redaction on both streams and a final successful child. Round counts 0 and 1001 exited 2 before building. Swift format passed. Independent read-only review found no blocker and recommended the extra redaction and final-success checks included here.

**Injected failures.** In a disposable copy only, omit the completion signal in the ordinary in-place callback and truncate the synthetic source just before the fallback publication case checks source integrity. Running `python3 Research/Sharing/run.py --coordinated 1` there exited 1 with exactly `FAIL in-place callback-timeout` and `FAIL fallback-publication source-integrity`. Both other cases passed. These controls demonstrate distinct diagnostics, with no inference about which condition caused the historical failures.

**Repository checks.** At `6b021fc` with draft evidence, `taskpolicy -b nice -n 15 scripts/test` passed the Debug build, 1,006 Swift tests (9 + 349 + 648) and 26 driver contracts. Removed the background scheduling policy during compilation to reduce contention for shared verification time. No test selections or deadlines changed. `python3 scripts/check-markdown.py` checked 634 links and `python3 Tests/Checks/markdown.py` passed four tests. Independent re-review found no remaining blocker for the isolated research changes. Native UI and packaging checks are outside this research-only diff. PR verification remains separate.
