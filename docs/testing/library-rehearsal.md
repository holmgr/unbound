# Rehearse a missing Library source with VoiceOver

Use this optional Debug host for [issue 56](https://github.com/holmgr/unbound/issues/56). It runs the real Reader scene and Library actions in one ordinary window. Library controls appear inline. The host omits the app toolbar, Open commands and drop targets. The [signed reader checks](app.md#saved-documents-and-library-changes), [release journeys](rehearsal.md) and [M4 gates](../../PROGRESS.md#reader-release-candidate) remain separate.

## Check the setup offscreen

From the checkout with the [pinned Xcode](../../TESTING.md#bootstrap), run

```sh
scripts/rehearse-library --check
```

The [launcher](../../scripts/rehearse-library) builds Debug test dependencies and links a temporary [host](../../Tests/Rehearsal/Library/Rehearsal.swift) outside the app, driver and test targets. The [check](../../Tests/Rehearsal/Library/Check.swift) runs eight recovery trials and six isolation checks without showing a window, taking the desktop lock, capturing the screen or sending live input. Each recovery trial checks the effective appearance and accessibility values, performs the repair and activates the scene’s Try Again button. Only the offscreen window’s appearance is overridden. The host has a 45-second limit after compilation. A pass leaves speech, keyboard delivery and live focus unverified.

## Run four owner trials per appearance

Use a disposable test login on a free, unlocked Mac. Enable VoiceOver and Full Keyboard Access yourself. Leave recording off. Use only the supplied PDFs. Avoid pasting, dropping files or changing the collection. Open one trial at a time. Exit 75 means the [desktop check](../../TESTING.md#native-desktop-coordination) is pending.

```sh
scripts/rehearse-library --manual local
scripts/rehearse-library --manual linked
```

Run **each command twice in Light and twice in Dark**, once per surface in each appearance. The manual host follows the system. The argument names the unavailable source.

Stay in the two listings. Opening a document, starting Forget or Manage, entering Storage or starting URL entry ends the trial. A change to the seeded collection also ends it. If you see “Rehearsal ended”, close the window and restart the trial.

| Argument | Missing source | What remains accessible |
| --- | --- | --- |
| `local` | On This Mac | The linked guide at tides.example.com, page 3 of 5, pinned offline |
| `linked` | Linked PDFs and Pinned | Harbor Notes.pdf on this Mac, page 2 |

1. On **Continue Reading**, listen for the failed source and find the remaining PDF, View Library and Try Again. Stay here for the first trial.
2. On the second trial activate **View Library**. Check that the covered screen is silent. All PDFs should report “Some sources unavailable” and the footer “1 PDF shown”. Select the missing source. Expect “Unavailable” and a recovery action. A zero count or “No Matching PDFs” is a failure.
3. Tab to **Try Again** and locate it with VoiceOver. Press **⇧⌘R** once to invoke the host’s Restore Source command without leaving the button. The warning should remain, with keyboard focus and the VoiceOver cursor undisturbed. Activate **Try Again** with VO-Space. Record any lost focus, misleading label, unexpected silence or repeated announcement.
4. On Continue Reading, expect both saved positions and the pinned status. In Library, expect the selected source to remain selected with one result. Listen for the count and check focus on the recovered list. Move the VoiceOver cursor to the recovered row. For `local`, require hearing **Page 2** for Harbor Notes. For `linked`, require hearing **Page 3 of 5** and **Pinned offline** for the guide. Mark a missing position or status as a failure even if the count is right. All PDFs should now contain two items.
5. Close the window or press **⌘Q**. Wait for the command to exit before starting again.

## Reset and record

Every run starts with a new temporary ordinary store, a generated local manual and a manual-only linked edition supplied by the loopback publisher. Only after both listings load does the host add one malformed record and refresh. [Restore Source](../../Tests/Rehearsal/Library/Manual.swift) removes just that record. The launcher accepts no paths and removes its temporary directory on exit. To cancel or recover from a failed setup, close the rehearsal and rerun the command. Never edit a reader profile to stage a failure.

Record the revision, macOS and Xcode builds, appearance, source, surface, observed speech and focus outcome as anonymous categories. Mark untried or blocked cases pending. Closing the host alone provides no pass evidence.
