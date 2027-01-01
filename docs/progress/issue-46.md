# Issue 46 · Unchanged core on iOS and macOS

29 December 2026 · Local research during M4 · [#46](https://github.com/holmgr/unbound/issues/46) under [#45](https://github.com/holmgr/unbound/issues/45) and [#62](https://github.com/holmgr/unbound/issues/62)

**The macOS 14 control passed. The provisional iOS 17 Simulator target failed with five errors in two files.** Both checks used the same 94 Swift sources. The failures concern persistent file grants and the signed identity used for private storage. No deployment floor or Mac release gate changed.

## Compiler evidence

`git status --short` was empty at `d5630c8c674067f2e8c11a30d790f8c61c83e8b2`. The [manifest](../../Package.swift) declares Swift 6, macOS 14 and the default source layout for `UnboundCore`. Its Git tree `378985b05860736f50df76c928ba821a49cb929d` contains 11 top-level files, 4 in Authorization, 7 in Extraction, 8 in Local, 24 in Refresh and 40 in Storage, including [LibraryPreview.swift](../../Sources/UnboundCore/Storage/LibraryPreview.swift) from the [Library work](https://github.com/holmgr/unbound/pull/43).

Apple M2 Pro (Mac14,9, 32 GiB), macOS 27.3 (26C62), Xcode 27.3 (27C47), Apple Swift 6.4.4 (`swiftlang-6.4.4.3.6`). The default Command Line Tools selection could not locate the Simulator SDK. The [documented process-local Xcode selection](../../TESTING.md#bootstrap) resolved both SDKs without changing system settings.

| Target | SDK and build | First run | Replay | Compiler result |
| --- | --- | ---: | ---: | --- |
| `arm64-apple-ios17.0-simulator` | iPhoneSimulator 27.3 (24C60) | 6.55 s | 5.05 s | Exit 1, expected failure |
| `arm64-apple-macosx14.0` | MacOSX 27.3 (26C57) | 5.77 s | 7.81 s | Exit 0, passed |

| Core location | Primary errors | API and operation |
| --- | ---: | --- |
| [MacOwnerChallenge.swift](../../Sources/UnboundCore/Authorization/MacOwnerChallenge.swift) 24–25 | 2 | `KeychainIdentity.current` cannot find `SecTaskCreateFromSelf` or `SecTaskCopyValueForEntitlement` when looking up `com.apple.application-identifier`. |
| [LocalFiles.swift](../../Sources/UnboundCore/Local/LocalFiles.swift) 113 | 2 | `makeBookmark` uses the unavailable creation options `.withSecurityScope` and `.securityScopeAllowOnlyReadAccess`. |
| [LocalFiles.swift](../../Sources/UnboundCore/Local/LocalFiles.swift) 133 | 1 | `read(bookmark:permit:)` uses the unavailable resolution option `.withSecurityScope`. |

Both runs produced the same five primary errors at the same locations on iOS and no diagnostics on macOS. Further errors may surface once these are resolved. Only the core was type-checked. No target was linked or run.

### Replay from the repository root

Run this block twice. Each invocation exports the pinned tree without substitutions. The two compiler invocations run sequentially at low priority, with one job each and fresh, separate temporary output and module caches. Times are wall seconds for each `nice … xcrun … swiftc` invocation. Compare the diagnostics above as well as the expected exit codes. The exit trap removes the export, caches and logs.

```sh
zsh -f <<'SH'
set -eu -o pipefail
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer LC_ALL=C
rev=d5630c8c674067f2e8c11a30d790f8c61c83e8b2
root=$(mktemp -d "${TMPDIR:-/tmp}/unbound-46.XXXXXXXX")
trap 'rm -rf -- "$root"' EXIT
git rev-parse "$rev:Sources/UnboundCore"
git archive "$rev" Sources/UnboundCore | tar -xf - -C "$root"
cd "$root"
inputs=(Sources/UnboundCore/**/*.swift(.))
print "files=${#inputs}"
[[ ${#inputs} == 94 ]]
sw_vers
xcodebuild -version
xcrun swiftc --version
probe() {
    local sdk=$1 triple=$2 dir="$root/$1" sdkpath rc=0
    mkdir "$dir"
    export TMPDIR="$dir/"
    sdkpath=$(xcrun --sdk "$sdk" --show-sdk-path)
    print "$triple $sdkpath"
    xcrun --sdk "$sdk" --show-sdk-build-version
    /usr/bin/time -p /usr/bin/nice -n 19 xcrun --sdk "$sdk" swiftc \
        -typecheck -parse-as-library -whole-module-optimization -j 1 \
        -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
        -module-name UnboundCore -package-name Unbound \
        -sdk "$sdkpath" -target "$triple" -diagnostic-style llvm \
        -module-cache-path "$dir/modules" -sdk-module-cache-path "$dir/sdk" \
        -Xcc "-fmodules-cache-path=$dir/clang" "${inputs[@]}" \
        >"$dir/result" 2>&1 || rc=$?
    print "$sdk exit=$rc"
    grep -E '(^|: )(fatal error|error|warning): |^real[[:space:]]' "$dir/result"
    [[ $rc == $3 ]]
}
probe iphonesimulator arm64-apple-ios17.0-simulator 1
probe macosx arm64-apple-macosx14.0 0
SH
```

## Native dependencies found by source inspection

The following inventory describes source references only. It does not establish that rendering, fixtures or tests compile on iOS.

### Rendering and its callers

Four of the 20 [UnboundRendering](../../Sources/UnboundRendering/) files import AppKit. All references to the native surfaces within this target are in those four files.

| File | Mac responsibilities and references |
| --- | --- |
| [NativeTypesetter.swift](../../Sources/UnboundRendering/NativeTypesetter.swift) | Builds attributed runs with `NSFont`, `NSFontManager`, paragraph styles and `NSColor`. Defines `NSColor.init(readerRGB:)` used by all three other files. |
| [NativeReader.swift](../../Sources/UnboundRendering/NativeReader.swift) | `NSScrollView` and `PassageView: NSTextView` use TextKit 2, `NativeTypesetter.render`, clip notifications, selection, cursor, menus, pasteboard and accessibility. |
| [OriginalReader.swift](../../Sources/UnboundRendering/OriginalReader.swift) | `NSView` hosts `SnapshotPDFView` (a PDFKit `PDFView` subclass) and the `PageShade` overlay. Uses Mac scrolling, accessibility, copy, menu and print hooks. |
| [ReaderCanvas.swift](../../Sources/UnboundRendering/ReaderCanvas.swift) | SwiftUI bridges both readers with `NSViewRepresentable`, `Color(nsColor:)` and window first-responder handling. `ViewportReporter.fill` also takes `NativeReader` directly. |

The remaining 16 files have no direct references to those surfaces, their helper types or `readerRGB`. They are `ReaderWindow`, `ReaderWindow+Recents`, `ReaderPreferences`, `ReaderRequest`, `ReaderProblem`, `OfferedSource`, `PublisherProblem`, `LocalReview`, `LinkReview`, `LinkRecovery`, `FileRemoval`, `WindowLibrary`, `LibrarySearch`, `LibraryDownload`, `LibraryManagement` and `LibraryStorage`.

[ReaderWindow](../../Sources/UnboundRendering/ReaderWindow.swift) and [OfferedSource](../../Sources/UnboundRendering/OfferedSource.swift) use `NSItemProvider` (Foundation) and `UTType` (UniformTypeIdentifiers) for drop and paste. Verify their URL, text and file-grant behavior separately. Library covers go through `LibraryPreview` and a permission-checked `CGImage`, displayed in [SavedPDFRow](../../App/SavedPDFRow.swift).

- The app consumes `ReaderCanvas` in [ReaderScene](../../App/ReaderScene.swift) and `readerRGB` in [ReadingAppearance](../../App/ReadingAppearance.swift). `UnboundViews` compiles the app views without the entry point. File panels, window lifecycle, editors, scheduling and menus still belong to the Mac host.
- [WebReaderTrial](../../Sources/RenderComparison/WebReaderTrial.swift) uses `readerRGB`, AppKit and WebKit. In [UnboundLab](../../Sources/UnboundLab/), `AtlasTrial`, `Experiment` and `ProtectedRender` use both readers, `LatencyTrial` and `TraversalTrial` use `NativeReader`, and `StorageTrial` uses `OriginalReader` without importing AppKit. `Experiment` also calls the two `SecTask` functions.
- Seven of 26 [rendering test files](../../Tests/UnboundRenderingTests/) import AppKit. `NativeReaderTests`, `OriginalReaderTests`, `ReaderCanvasTests`, `DocumentLifetimeTests`, `TypesettingTests` and `ViewportTests` refer directly to the surfaces or typesetter. `FileDropTests` exercises provider handling. The other 19 files still belong to the same test target. Preserve [the late Find regression](../../Tests/UnboundRenderingTests/ReaderRevisionTests.swift) from [#44](https://github.com/holmgr/unbound/issues/44), merged in [#55](https://github.com/holmgr/unbound/pull/55).
- Keep [WebReaderTests](../../Tests/RenderComparisonTests/WebReaderTests.swift), [Mac scene tests](../../Tests/UnboundSceneTests/) and [window tests](../../UITests/) on Mac. Of 45 scene files, 41 import AppKit and 18 reference the readers directly, including `StyleSceneTests` which also calls `readerRGB`.

### Fixtures and host tests

[UnboundCoreTests](../../Tests/UnboundCoreTests/) depends on the entire nine-file [UnboundFixtures](../../Sources/UnboundFixtures/) target. Filtering tests would still compile those dependencies.

- [TextContrast.swift](../../Sources/UnboundFixtures/TextContrast.swift) extends `NSBitmapImageRep` and returns `NSColor` from `measuredRGB`. `ContinueReadingTests` and `LinkEntrySceneTests` use `textContrast`. Mac UI consumers are `Contrast`, `LibraryTests`, `LocalReadingTests`, `PixelTests` and `WelcomeTests`.
- [TLSTests.swift](../../Tests/UnboundCoreTests/TLSTests.swift) uses `Process` and pipes to launch [the Python TLS fixture](../../Tests/Driver/https_fixture.py) on the host. [ColdRestart.swift](../../Sources/UnboundDriver/ColdRestart.swift) also spawns a process. The driver and lab use [ForcedExit.swift](../../Sources/UnboundFixtures/ForcedExit.swift) for interruption trials. Keep these, the Mac identity tests and the existing Mac suite intact.
- A minimal synthetic fixture set is [ReferenceManual](../../Sources/UnboundFixtures/ReferenceManual.swift), [SyntheticPDF](../../Sources/UnboundFixtures/SyntheticPDF.swift) and [ScaleManual](../../Sources/UnboundFixtures/ScaleManual.swift). The writer references `Chart.size` and `Chart.append` from the third file at compile time, even if a test never requests charts. `FixtureWindowClock`, `LocalPublisher`, `MarkerCheck` and `SurveyMetrics` are unnecessary for that first check.

Reproduce the counts and reference search at the measured revision.

```sh
rev=d5630c8c674067f2e8c11a30d790f8c61c83e8b2
git ls-tree -r --name-only "$rev" -- Sources Tests App UITests |
    awk -F/ '/\.swift$/ { print (NF == 2 ? $1 : $1 "/" $2) }' | sort | uniq -c
git grep -nE 'import AppKit|NS[A-Z]|UTType|readerRGB' "$rev" -- Sources/UnboundRendering
names='NativeReader|NativeTypesetter|OriginalReader|ReaderCanvas|PassageView|SnapshotPDFView|readerRGB'
names="$names|textContrast|measuredRGB|Process|MacOwnerChallenge|Chart"
git grep -nE "import AppKit|(^|[^[:alnum:]_])($names)([^[:alnum:]_]|$)" "$rev" -- \
    'Sources/**/*.swift' 'App/*.swift' 'Tests/**/*.swift' 'UITests/*.swift'
```

## Smallest next separation

1. **After [#63](https://github.com/holmgr/unbound/issues/63) passes**, start [#47](https://github.com/holmgr/unbound/issues/47) with Mac characterization of [grant balancing and stale recovery](../../Tests/UnboundCoreTests/LocalBookmarkTests.swift), [signed identity and key scope](../../Tests/UnboundCoreTests/MacOwnerChallengeTests.swift), [cancellation and interrupted removal](../../Tests/UnboundCoreTests/DeviceAuthenticatorTests.swift). Isolate bookmark creation and resolution alongside the existing `FileGrant` boundary. Keep explicit acquisition, coordinated reads, permit checks and relink policy shared. Dropping the read-only options would change the grant.
2. Keep the concrete identity lookup and `MacOwnerChallenge` construction on Mac. [PrivateLibraryRemoval.swift](../../Sources/UnboundCore/Storage/PrivateLibraryRemoval.swift) line 90 constructs the challenge for startup cleanup. The public `WindowSession.privateWindow` factory in `MacOwnerChallenge.swift` constructs it for a window. Preserve the injected [OwnerChallenge](../../Sources/UnboundCore/Authorization/DeviceAuthenticator.swift) path, cleanup ordering and [private storage rules](../decisions/002-private-storage.md). Unsupported mobile grants, private open and key deletion must remain unavailable. No ordinary fallback or substitute credentials.
3. Build the actual core first. Use a small test-only target with the three synthetic sources for [visible-page extraction and source mapping](../../Tests/UnboundCoreTests/SourcePDFTests.swift) and [locked command denial](../../Tests/UnboundCoreTests/WindowSessionTests.swift). Then [#48](https://github.com/holmgr/unbound/issues/48) can keep the four Mac files behind a single macOS source boundary in `UnboundRendering`, avoiding a move of the other 16 files. Keep `ReaderWindow`, Library, Find, bookmarks and revision choices shared around [ReadingPresentation](../../Sources/UnboundCore/ReadingPresentation.swift) and [WindowSession](../../Sources/UnboundCore/WindowSession.swift). Use the existing `ReadingSurface` binding and clearing contract for each platform’s views.

**Report checks passed.** Replayed both blocks, compared compiler diagnostics and verified all nine GitHub links against the issues and pull requests. `python3 scripts/check-markdown.py`, `python3 Tests/Checks/markdown.py` and `git diff --cached --check` cover the local documentation change.

**Out of scope for this local measurement.** `scripts/test`, hosted checks and package builds were deferred to keep M4 capacity available. No simulator or app launch, hardware authentication, signing, desktop interaction or personal profile access. Actual mobile builds and runtime behavior remain unverified. No work on #47 started.
