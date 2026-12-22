# M0 renderer comparison

Use TextKit 2 for the next reversible reading experiments. Both views use the same source positions, window permits and bounded flows. Keep WebKit in the development package. A final decision 005 depends on the missing human accessibility, protected rendering and memory evidence. No storage format depends on either renderer.

## Reading the same passage

Both candidates drew the complete serif text, lists, headings and italic passages in the [paired manual](fixtures.md) on light and dark canvases. The native selection survived larger type, a palette change, adding pages on both sides and resizing. The script-free WebKit view found the marked phrase, but recreating the document to change appearance lost the viewport. WebKit also used heavier headings and required a client network entitlement to start its separate process on this Mac. The generated document has no base URL, a restrictive content security policy, disabled scripts, nonpersistent storage and denied external navigation.

PDFKit shows Original for either candidate. A bitmap check detected a blank page even when PDFKit reported correct navigation. Loading a page before aligning its selection fixes that case. The gauge retains its white paper, blue water and yellow markings while its surroundings change. Keep dimming opt-in and display-only.

Both experiments cleared bound content when the owning window locked or disappeared. The [synthetic sandbox checks](../TESTING.md#renderer-experiments) found no marker in the inspected regular files after normal or forced termination. Authentication was injected. Neither those probes nor a cleared text accessibility value establish end-to-end privacy or VoiceOver support.

## Measurements

M2 Pro, Mac14,9, 32 GB, macOS 27.3 (26C62), Xcode 27.3 (27C47), 22 December 2026. Warm, ad hoc signed Release lab processes. Milliseconds at the 19th of 20 ordered samples per cell. First-page results from `c211e77` and `8b9c94b`, traversal from `7b5e47b`.

| Engine and scheme | Local open | Cache reopen | Draw 15 pages | Page down | Reveal match |
| --- | ---: | ---: | ---: | ---: | ---: |
| TextKit 2 Light | 16.71 | 17.71 | 22.21 | 10.79 | 12.14 |
| TextKit 2 Dark | 16.27 | 15.03 | 22.10 | 11.12 | 12.30 |
| WebKit Light | 113.29 | 111.12 | 84.39 | 34.34 | 15.17 |
| WebKit Dark | 114.13 | 112.43 | 87.25 | 34.44 | 14.98 |

The [opening timer](../TESTING.md#first-page-timings) covers first-page extraction. The [traversal timer](../TESTING.md#large-document-traversal) starts after extraction and shared search, includes bitmap ink checks and stops after the image changes. WebKit repeats the search internally. These values exclude process launch and visible presentation. They support trying small, progressively expanded native pages. They cannot establish smooth scrolling.

The [illustrated trial](../TESTING.md#illustrated-memory-trial) failed. Early 20-cycle peaks exceeded 2.4 GB. Bounded reads, anonymous snapshot buffers, explicit view teardown and a revised extraction path reduced later process peaks below 0.5 GB. The 120 ms post-close medians still grew across groups. At `fe1d1b5` the local TextKit medians were 272, 299, 300 and 305 MB. An extended ordinary 60-close TextKit probe showed zero reported leaks and a later decrease in footprint. A queued PDFKit page held one 100 MiB snapshot briefly. WebKit helper process memory remains unmeasured. Keep the 1 GB limit and trend check unchanged. Run the signed app through the real window lifecycle and inspect hitches in Instruments on the 16 GB reference Mac.

## Before adoption

Compare VoiceOver landmarks, reading order, find and selection, Original links and focus recovery on both candidates. Repeat the private trial with system authentication and the release lock lifecycle. Check first frames, scrolling, in-use memory and the existing post-close gate. Revisit the rendering approach if neither candidate passes. Keep WebKit out of the archive while evaluating the native approach.
