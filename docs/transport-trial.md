# M0 publisher transport trial

[Decision 003](decisions/003-offline-caching.md) governs storage and contact with publishers. The following implementation choices remain subject to review.

## Requests and redirects

Each hop gets a new [ephemeral session](https://developer.apple.com/documentation/foundation/urlsessionconfiguration/ephemeral) with HTTP cookie, credential and URL cache stores disabled, explicit timeouts and a fixed PDF request variant. Automatic checks disallow constrained and expensive paths. Keep normal server trust evaluation. Reject other authentication challenges. Use the [redirection callback](https://developer.apple.com/documentation/foundation/urlsessiontaskdelegate/urlsession(_:task:willperformhttpredirection:newrequest:completionhandler:)) to decline automatic redirects. Resolve relative locations against the current logical publisher, validate again and build a new GET. Never reuse arbitrary headers. A conditional header can accompany only the exact stored effective URL. Stop at a cycle or after five redirects.

The public route rejects credentials, downgrade, ambiguous hosts and nonpublic numeric addresses. Check every answer from the bounded system resolver. Address tests use literal numbers and injected answers, based on the [IPv4](https://www.iana.org/assignments/iana-ipv4-special-registry/iana-ipv4-special-registry.xhtml) and [IPv6](https://www.iana.org/assignments/iana-ipv6-special-registry/iana-ipv6-special-registry.xhtml) special-purpose registries. The allowlist deliberately excludes some special ranges that could be globally reachable. Two resolver workers can remain occupied until system calls return. A late answer cannot resume a timed-out or cancelled transfer.

Check every reported [remote address](https://developer.apple.com/documentation/foundation/urlsessiontasktransactionmetrics/remoteaddress) before accepting the response or proceeding to a redirect. Missing metrics fail closed. These metrics arrive after contact and can describe a relay or proxy. The preflight lookup and URLSession's lookup are separate. A DNS change between them can cause a connection attempt before the peer is checked. This remains a safety review item. Do not claim address pinning. Keep the system TLS trust and hostname checks in place.

## Bytes and cancellation

Use data tasks because a download task can put the response into an unprotected temporary file. Choose storage after parsing the headers and before consuming chunks. Keep a maximum of four queued chunks of at most 256 KiB each on a dedicated serial delegate queue, separate from buffers owned by the system. Back pressure applies only to that queue. Each queued event owns its slot through consumption or discard. A previous implementation returned slots only after delivery. A busy cancellation left unreachable slots and reproducibly crashed during semaphore destruction.

For a permitted private response the storage worker seals each chunk before writing. A no-store body remains in bounded memory. Check byte counts, PDF structure and edge pages before publication. Failures remove stages and preserve the prior permitted version. For a conditional response without usable bytes retry once without validators. Save failed attempts separately from successful verification. On revocation, cancel the data task and stop the stream immediately. Never wait for the storage worker on the lock path.

## Scope of evidence

See [controlled transport tests](../TESTING.md#publisher-transport) and [system TLS checks](../TESTING.md#system-tls-checks). Loopback routing, server capability, test keys and scripted replies belong to development targets. The sandboxed interruption trial uses 100 MiB of synthetic PDF data and an in-process server, so its process memory includes the sender. Measure reader memory separately. No app test needs a public destination. Positive platform trust needs an isolated preprovisioned test identity.
