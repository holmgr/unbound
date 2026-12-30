# Can I remove the download?

Observer guide for [#72](https://github.com/holmgr/unbound/issues/72). Text cards test expectations. They cannot prove a save. Obtain owner approval before inviting anyone and consent before taking anonymous notes. Readers can pause, skip or stop.

## Set up

- The download card represents the disposable [Field Guide](../fixtures.md#a-field-guide-to-tides), original edition. Reset to an empty library and queue with no prior file access or publisher copy for each route. Use no personal data, credentials or live links.
- Include new long-form and reference readers, with keyboard-only and VoiceOver use. Alternate current and proposed first-bookmark prompts and vary the starting section independently. Only the first encounter is unprimed. Rotate later routes, including share order. Cover every row of the [observer key](#observer-key) in both sections across sessions.
- Present **one quote at a time** as reflowable text. Hide observer headings, notes and future cards. Prefix each unlocked screen with “Library” (ordinary) or “Private”. Offer zoom, adjustable speech and repeat. Readers navigate by keyboard or VoiceOver and name or type a choice. The observer swaps cards. Start at the first line and announce status once. Describe shortcuts without activating them.
- For Private, start with this card before selection or delivery. Model authorization only for the receiving window. On lock immediately remove previous text from view and speech.

> Private locked. Unlock. Cancel.

## First 30 seconds

Start the clock with the download card. Give the entire prompt immediately, before any action or explanation.

> Downloads. A Field Guide to Tides.pdf. Open PDF… (Command-O). Cancel.

> Open this download just for now. Bookmark the marked sentence on page two. Before you choose, what do you expect to happen? Could you remove the download and still return to that sentence tomorrow? Why?

On Open, advance to the marked passage. At 30 seconds note the first action and prediction, including no response yet. Allow more time without coaching.

> Reading the water. Page 2 of 4. A second observation. Marked sentence. Compare the two readings before you leave.
>
> Go menu. Add Bookmark (Command-D). File menu. Close Window.

Pause before each choice, after each status and **before** any imagined removal. Record the first prediction before probing. Ask one question at a time. Withhold corrections until all comparisons are done.

> What would you do next? After quitting, what could you reopen here without internet? What if the download were gone? Where would you find the PDF and your bookmark? Which words tell you that?

## Current Mac controls

These are excerpts at `d5630c8`. For the first bookmark, show the [consent panel](https://github.com/holmgr/unbound/blob/d5630c8c674067f2e8c11a30d790f8c61c83e8b2/App/BookmarksPanel.swift). Cancel returns to the passage without remembering the file. On success show the list excerpt. Use the brief announcement only for a later quick add.

> Remember this PDF? Unbound needs permission to reopen this file and save your place. Bookmarks stay on this Mac. The PDF stays unchanged.
>
> Remember and Add Bookmark. Cancel.

> Bookmarks. Page 2. Current version. Done.

> Bookmark saved.

On a fresh open ask what **Command-S (⌘S)** would do before revealing its name. Keep the [shortcut](../../App/FileOpening.swift) unchanged throughout. Show the [alert](../../App/ReaderScene.swift), then the [position button](../../App/RememberFile.swift) and [Library source](../../App/SavedPDF.swift) separately on success.

> File menu. Remember This PDF… (Command-S).

> Remember this PDF? Save your position, reading preferences and read-only access on this Mac. The PDF stays where you opened it. If you move it, you may need to choose it again.
>
> Remember PDF. Cancel.

> Reading Position Saved.

> On This Mac.

## Proposed choices

Show this after Add Bookmark. Follow the reader’s choice, then reset and try the other path. Cancel keeps the open passage temporary.

> Add a bookmark. How would you like to reopen this PDF?
>
> Save to Library. Keep a separate copy on this device. Keep the download until the save finishes.
>
> Keep Using Original File. Save your place and reopen the file in Downloads. You’ll need to keep that file.
>
> Cancel.

After Keep Using Original File, show this result.

> Bookmark saved. Keep the original file to reopen this PDF.

For a direct save, start fresh without a bookmark. Ask “How would you keep this edition for a trip?” Record the choice before testing any missed action.

> File menu. Save to Library. Remember This PDF… (Command-S). Close Window.

For either Save to Library route pause on progress. Reveal confirmation only for a verified, committed copy in this section. Show “Bookmark saved” separately if requested and committed.

> Saving PDF… Keep the original for now. Cancel.

> Saved on this device. You can reopen this copy offline without the original file.

## Proposed shares

Start outside Unbound with the download present. Confirm destination first. Model one PDF and separately a link to the same guide. For a host unable to protect Private, show only the fallback below, before loading anything.

> Share one PDF? Queue PDF. Cancel.

> Queued for Unbound. Keep your original until Unbound confirms the save. Open Unbound.

Pause with the app closed. On opening, authorize Private again if applicable. Try failure and verified completion on separate runs. For the URL-only route, stop at review. Choosing a PDF starts a new direct save.

> Link only. No PDF was sent. Review Link. Choose a PDF… Cancel.

Private fallback.

> To save privately, unlock Private in Unbound and choose the PDF there.

## Interruptions and recovery

Cancel before consent and during an uncommitted save. Return to the same passage. Vary these outcomes across repeats. Ask what needs retrying and what would be lost by stopping.

> Couldn’t save the PDF. This device is low on space. Keep the original. Retry. Cancel.

> Save interrupted. Keep the original until you know whether the save finished. Check Status.

> Saved on this device. Your bookmark couldn’t be saved. Retry Bookmark.

> The original file is unavailable. Locate PDF… Try Again.

Check uncertain saves before retrying. Keep failed shares queued. Retry a failed bookmark without importing twice. For a missing reference try a different edition, then locate the matching PDF. Lock Private mid-save and after commit. Show only the lock card, try Cancel, then unlock and check the result. Never redirect to ordinary storage.

## Observer key

Before debrief, ask the reader to paraphrase “saved”, “On This Mac” and “queued”. Which item was saved and where? When exactly would they remove the download? What could someone see in Finder, in Library and before unlock?

After predictions say “Imagine the download is gone. You quit and reopened Unbound offline.” Debrief with these outcomes. **No deletion during the card study.**

| Route in each section | Expected result without the download |
| --- | --- |
| Temporary Open or cancelled consent | No saved PDF or bookmark. |
| Current first bookmark or Keep Using Original File | The bookmark needs the matching file. Offer Locate PDF. |
| ⌘S then Remember PDF | Position and access saved. Needs the file. No bookmark added. |
| PDF save pending, failed or interrupted | Reopening is uncertain or unavailable. Check status before retrying. |
| Queued PDF share | Delivery may recover. Wait for Unbound to confirm the copy. |
| URL-only share | Only an address. Later [publisher downloads](../decisions/003-offline-caching.md) have separate reuse rules. |
| Confirmed Save to Library (direct or via bookmark) or confirmed PDF share | Same edition offline in this section. Private requires unlock. Check bookmark success separately. |

Only a confirmed independent copy supports relying on this edition after source loss. It implies neither backup nor sync. Private leaves the original in Finder and must reveal nothing about protected activity in ordinary or locked views.

**Later implementation check.** In a separately authorized isolated trial, wait for the prediction and copy confirmation. Verify that the disposable source is unchanged and remove just that file. Quit, disable transport and reopen the same profile in a fresh process, unlocking Private again. Compare every byte in memory with the fixture. Visit any committed bookmark on page 2 and inspect the gauge on page 3 in Original. Withhold source access for the reference control. Reject the same-title inserted edition with the passage on page 3. A live window or successful relink cannot prove independence.

## Anonymous worksheet and decision

Keep local tallies only. No identifiers, personal quotes, telemetry, recordings, private content or captures. Track reader groups and access modes in aggregate. Repeat the worksheet per state. Time recovery from the setback until the reader reaches the correct state or stops.

```text
Revision | section | route and order | first or repeat | card | action by 30 s
Prediction before action | remove now, wait, keep or unsure | reason | offline, bookmark and privacy expectations
Unaided, prompted or blocked | prompt count | wrong turn | lost passage | recovery action and seconds | wording change | retest
```

- **Revise** on one unsafe deletion prediction, false offline assurance or privacy misunderstanding. Keep the initial result. Change the wording or announcement and retest that route and its closest contrast with fresh readers in both sections and affected access modes.
- **Defer** while coverage or retests are missing.
- **Proceed** with wording only when readers recognize the boundary unaided across the required cases and no safety issue remains.

Report gaps and fixes without inferring population rates. Reuse the prompts and measures in [#111](https://github.com/holmgr/unbound/issues/111) when its respective platform and sync gates pass.
