# M0 publisher transport trial

[Decision 003](decisions/003-offline-caching.md) governs storage and contact with publishers. The following implementation choices remain subject to review.

## Requests and redirects

Each hop gets a new [ephemeral session](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/ephemeral) with HTTP cookie, credential and URL cache stores disabled, explicit timeouts and a fixed PDF request variant. Automatic checks disallow constrained and expensive paths. Keep normal server trust evaluation. Reject other authentication challenges. Use the [redirection callback](https://developer.apple.com/documentation/foundation/urlsessiontaskdelegate/urlsession(_:task:willperformhttpredirection:newrequest:completionhandler:)) to decline automatic redirects. Resolve relative locations against the current logical publisher, validate again and build a new GET. Never reuse arbitrary headers. A conditional header can accompany only the exact stored effective URL. Stop at a cycle or after five redirects.

The public route rejects credentials, downgrade, ambiguous hosts and nonpublic numeric addresses. Check every answer from the bounded system resolver. Address tests use literal numbers and injected answers, based on the [IPv4](https://www.iana.org/assignments/iana-ipv4-special-registry/iana-ipv4-special-registry.xhtml) and [IPv6](https://www.iana.org/assignments/iana-ipv6-special-registry/iana-ipv6-special-registry.xhtml) special-purpose registries. The allowlist deliberately excludes some special ranges that could be globally reachable. Two resolver workers can remain occupied until system calls return. A late answer cannot resume a timed-out or cancelled transfer.

### Binding the connection to the checked addresses

The first version checked URLSession [remote address metrics](https://developer.apple.com/documentation/foundation/urlsessiontasktransactionmetrics/remoteaddress) after the request. A controlled address change showed why this was too late. The rejected local peer had already received a GET. A separate disposable probe found that streams captured from a stream task accepted SSL property calls but did not start a TLS handshake. Neither path is used for publisher requests.

Give a fresh ephemeral URLSession data task a session-only [URLProtocol](https://developer.apple.com/documentation/foundation/urlprotocol) for each hop. The task URL is opaque and has no built-in HTTP handler. No global interception, second DNS lookup, embedded server or fallback to an unchecked connection. Resolve the real host once for that hop. Reject the entire answer set if any address fails. Build only numeric [Network.framework endpoints](https://developer.apple.com/documentation/network/nwendpoint/host) from the checked values. Reject any substitution by the connection factory before starting the connection. Require a matching remote endpoint and a direct establishment report before sending a GET. Up to four candidate addresses can be tried before sending the request. Never retry a sent request under this mechanism.

Use system TLS with at least TLS 1.2 and [the publisher's name for certificate verification](https://developer.apple.com/documentation/security/sec_protocol_options_set_tls_server_name(_:_:)). Do not install a trust callback or exceptions. The test server observes the original DNS name during the handshake and rejects the test if any HTTP request arrives with an untrusted certificate. The direct socket supplies its own protocol and cost constraints. Require HTTP/1.1 negotiation or the default HTTP/1.x path. Reapply the original authority and percent-encoded request target without reusing proposed headers.

Use a conservative [HTTP/1.1](https://www.rfc-editor.org/rfc/rfc9112.html) subset for those connections. A single GET and close. Limit headers to 64 KiB and bound informational replies and chunk overhead. Support fixed length, connection close and chunked responses. Reject conflicting framing, duplicate singleton headers, ambiguous lengths, oversized content, injected fields, trailers and truncation. Preserve all Cache-Control and Vary directives. Never retain cookies. This trades compatibility and HTTP/2 performance for destination control. Direct transport can fail on proxy-only networks. The OS may still use managed network infrastructure, DNS services or a VPN. A proxy report cannot authorize a transfer. The app cannot verify how an administrator routes packets beyond the local network stack.

## Bytes and cancellation

Use data tasks because a download task can put the response into an unprotected temporary file. Choose storage after parsing the headers and before consuming chunks. Keep URLProtocol callbacks on their loading run loop. A private pipe wakes that run loop with one signal byte. All document data stays in memory until the storage decision. A bounded handoff waits for the consumer's acknowledgment of a batch of at most 64 KiB before receiving another. The URLSession delegate independently caps queued events. A first experiment stalled on short bodies while Foundation waited to determine their media type. Set the internal media type only after the actual publisher headers pass the wire checks. Tests include 1-byte and 200-byte bodies, a stalled consumer, cancellation and repeated teardown.

A previous delegate implementation returned slots only after delivery. A busy cancellation left unreachable slots and reproducibly crashed during semaphore destruction. Each queued event now owns its slot through consumption or discard.

For a permitted private response the storage worker seals each chunk before writing. A no-store body remains in bounded memory. Check byte counts, PDF structure and edge pages before publication. Failures remove stages and preserve the prior permitted version. For a conditional response without usable bytes retry once without validators. Save failed attempts separately from successful verification. On revocation, cancel the data task and stop the stream immediately. Never wait for the storage worker on the lock path.

## Explicit online reuse

For an explicit open or View Update that requires validation, bind an unchanged result to its unique check ID, authenticated session, single-use open ticket, document and exact publisher revision. Confirm the check ID again before publishing the view or committing the acceptance. A new check supersedes it, even at the same virtual instant. Background checks never create an opening capability. A changed response requires a new decision. An existing window retains its reading. An expired or damaged copy cannot present an active offline pin. Keep the requested pin preference separately through revalidation. A no-store withdrawal removes the pin for the affected default.

## Scope of evidence

See [controlled transport tests](../TESTING.md#publisher-transport) and [system TLS checks](../TESTING.md#system-tls-checks). Loopback routing, server capability, test keys and scripted replies belong to development targets. The sandboxed interruption trial uses 100 MiB of synthetic PDF data and an in-process server, so its process memory includes the sender. Measure reader memory separately. No app test needs a public destination. Positive platform trust needs an isolated preprovisioned test identity.

## Publishers returning to earlier bytes

When B follows A and the publisher returns to A, the link keeps A’s original revision ID, window positions and immutable file where intact. The user’s accepted default can still be B. A response that matches the default can validate that view. It never gives a different revision the right to open. Each validated view remains tied to one request and one window ticket.

For a full body, compare the digest and byte count against the publisher copy and earlier retained copies at the same effective URL. All supported request variants have fixed header values. An identical consecutive 200 after a redirect replaces the current response and policy, including denial of storage. Historical matching across unrelated redirect destinations could apply a new host’s policy to an earlier distinct source. Validators are always replaced by the new 200 and never sent to another URL.

A 304 names the exact conditional request. For old catalogs with duplicates, also require equal target, validator fields and bytes before applying it to another copy. Merge headers on each copy individually so an omitted directive cannot relax an older response. A storage withdrawal commits the removal of matching references and quoted text before unlinking, as in the [storage trial](storage-trial.md).

## Automatic updates and retry timing

Store the choice alongside a permitted link at first commit. A stored record without a choice predates the consent UI and falls back to manual checks. This avoids inferring ongoing permission from a one-time request.

Use the latest verified publisher response for freshness, even when the reader deferred that revision. On open, a stale response is eligible. Scheduled work is eligible after one day and only once stale. If the publisher requires a separate online-only request, wait for the reader to choose it. No successful background check grants permission to reopen a restricted view. An explicit check can run during the retry delay.

Treat an unacknowledged attempt as interrupted on restart. The next eligible retry starts at five minutes. Double the delay per failed attempt up to a day and reset it on a verified response. An immediate retry on every activation could repeatedly contact an unavailable host. A fixed daily delay would leave a short outage visible too long. Enumerate only document IDs from authorized metadata. Repeat the checks in the transaction reserving the request, since the user can change the preference or lock between enumeration and dispatch.

### Checks while the app is running

Use [NSBackgroundActivityScheduler](https://developer.apple.com/documentation/foundation/nsbackgroundactivityscheduler) with the app’s bundle identifier and a constant suffix. The identifier contains no source, profile or window data. Request an hourly opportunity at background priority with fifteen minutes of tolerance. An early daily wake could otherwise leave a due document waiting for most of another day. Eligibility still comes from the daily threshold, freshness, retry delay and consent above. The system can defer work. Honor deferral between documents and complete each activity once. The system accepts the deferral question only while that activity runs and raises an Objective-C exception otherwise, so passes started by launch, wake or unlock proceed without asking.

Catch up on launch and wake without opening a reader. A private window contributes its live authorization only after a successful unlock. No prompt, user activity credit, login item or helper is needed. Process at most one scheduled transfer in each library at once. This leaves capacity for direct actions. Cancel on quit, detach callbacks from the prior app lifetime and create fresh work only if quitting is cancelled. Use an injected clock, activity and loopback publisher to check ordering and cancellation without depending on the machine’s power state.

## Simultaneous checks

One library store owns a queue with at most two publisher checks running. Keep one active check per document to protect the validator sequence. Join callers only for the same document, transport, trigger and network cost policy. All production clients for one store use its production route. Separately injected test transports have distinct identities. Ordinary windows can share a result. Private callers must also share the exact live authorization generation. A view validation still needs its own request and open ticket.

When a caller cancels its wait, other subscribers keep the transfer. When the last caller cancels, cancel the transfer and wait for cleanup before reusing the slot. Remove queued callers on revocation and check authority again before delivering progress and results. Different triggers queue independently because an open and a daily check can have different eligibility. Recheck the schedule when dispatching queued work.

Closing the first ordinary reader used to revoke the shared transfer for all subscribers. A shared ordinary check now has a permit that ends with the last subscriber. Revoke that permit synchronously when the final reader closes. Keep each private check tied to its original grant.

An explicit validation competes for the same two slots. Give a waiting opener first choice of the next free slot for its document. Keep it through the authorized publication, mapping decision, failure or cancellation. Releasing immediately after HTTP would let another check replace the validator before the PDF could open. A held no-cache transfer overlapped in both directions before this change. The loopback tests now require two separate responses and deny a locked waiter before it can connect. A readable offline copy still opens without entering this queue.

### Consent and simultaneous openings

The [first registration](../Sources/UnboundCore/Storage/FirstOpen.swift) reserves the entered address within its library and protection scope. Compare addresses in memory using a per-request random key. A temporary no-store source never needs a database row, address file or stable hash. An exclusive advisory lock on the shared app library parent prevents a second process from racing a first registration. Within one app, unrelated addresses and scopes can proceed together. Another process can still read known links, but it can encounter a retryable conflict on an unrelated first registration. This conservative tradeoff avoids leaving per-address lock files behind.

A window joining the first successful registration has to reopen that precise document. Reuse an eligible offline copy, make another request for no-cache and fetch independently after no-store. Forgetting the source or removing its download invalidates pending approvals. An opaque identifier changes at each removal, even when a later download restores identical bytes and the same revision ID.

Changing to manual updates clears the exact automatic reservation inside the preference transaction. A later change back cannot revive that work. Check consent before lookup, connect, each GET and publication. Watch the reservation with a [file-system dispatch source](https://developer.apple.com/documentation/dispatch/dispatchsource/makefilesystemobjectsource%28filedescriptor%3Aeventmask%3Aqueue%3A%29) so an idle socket can stop without waiting for another response byte. Close the descriptor from its [cancellation handler](https://developer.apple.com/library/archive/documentation/General/Conceptual/ConcurrencyProgrammingGuide/GCDWorkQueues/GCDWorkQueues.html). File events trigger cancellation only. The catalog and the live window grant decide whether a request is permitted.
