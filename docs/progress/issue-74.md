# P3 · Safe PDF export research

## File-only publication

29 December 2026 · [#74](https://github.com/holmgr/unbound/issues/74) under [#64](https://github.com/holmgr/unbound/issues/64) and [#62](https://github.com/holmgr/unbound/issues/62) · isolated research during M4 · base `d5630c8`, experiment `e3a2c29` · Mac14,9, arm64, macOS 27.3 (26C62), Xcode 27.3 (27C47), Swift 6 mode targeting macOS 14.

**Passed locally** Run from the repository root. The [runner](../../Research/Export/check.py) builds the standalone [probe](../../Research/Export/Probe.swift) in a temporary directory. No dependency, app, window, credential, service or existing profile is required.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
python3 Research/Export/check.py
xcrun swift-format lint --strict -r Research/Export
```

At this revision nine ordinary trials and lint passed. Two generated one-page PDFs have equal length and different random passages. Both the displayed earlier edition and the current edition matched byte for byte. The child's additional sandbox policy restricted fixture access to the body, stage and one destination. Opening the destination directory and creating a sibling both failed with `EPERM`. With the destination grant absent publication failed. Existing, case-variant and last-moment competing names on this case-insensitive volume survived unchanged, as did the source, a hard link and a symbolic link. The initial symbolic-link expectation failed because the kernel returned `ELOOP` instead of `EEXIST`. The updated test requires that distinction and checks the link and its referent. The empty worker control failed the earlier-edition test as intended.

The worker exclusively creates a 0600 file in its own scratch space and unlinks it while empty. After checking zero links, it writes through the open descriptor and verifies the entire body including EOF. [Darwin clonefile(2)](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/man/man2/clonefile.2) describes exclusive, same-filesystem creation. Here `fclonefileat` accepted the unnamed source with `CLONE_NOFOLLOW_ANY | CLONE_NOOWNERCOPY`. Reopening the result with symlink traversal disabled verified its bytes and checked the pathname still named the inspected inode. This avoids a sibling temporary file, an existence-check race and an externally visible partially written file. No overwrite, direct-write fallback or destination cleanup is attempted.

**Pending** The deprecated `sandbox-exec` policy is a local restriction experiment. An early minimal policy aborted at process startup. The replay imports the OS runtime rules and denies network access. Neither this policy nor compiling for 14 proves how an actual signed Save panel extension works. Test private interruption, authorization and disclosure next. No storage adoption or M4 change follows from this result.

## Private disclosure and interruption

29 December 2026 · P3 · `e5f41ee` shared harness, `9afd151` protected copies, `1c583df` failure handling · same machine, toolchain and replay commands as above.

**Passed locally** In addition to the nine ordinary trials the runner now checks 67 private child processes and one marker detector control. The worker seals the synthetic displayed edition with an ephemeral CryptoKit AES-GCM key. Only the ciphertext is named in fixture storage. The test treats the first plaintext write to the unlinked descriptor as potential disclosure, even though no destination path exists yet. The descriptor can still be disk-backed. This is a research candidate subject to [decision 002](../decisions/002-private-storage.md) review. It does not establish that plaintext staging is acceptable for adoption.

- Both private editions passed. Selection alone, a modeled provider, a different window, a new generation after unlock, a changed edition, withdrawn eligibility and a redirected path all failed closed. The last five were injected separately before the first plaintext write and immediately before cloning. The worker consumes an explicit simulated approval for the selected request. No device or production authorization was used.
- At each of 15 barriers the parent separately injected lock, cancellation and real child `SIGKILL`. The eleven prepublication stops in each series left only the sealed body. The four stops from publication through a lost completion left the exact PDF. The parent inspected the disposable tree while the child waited and again after exit, before cleanup. It rejected unexpected names, links, PDF headers and synthetic markers in the protected body, confirmed the body stayed unchanged and independently compared every expected external file. A deliberate marker was detected. These checks cover named files within the isolated tree, not open anonymous blocks, swap, snapshots, OS caches, system panel state or provider storage.
- A late competitor survived. Withdrawing POSIX write permission after selection denied publication. This does not emulate revoking a live security extension. A per-child file-size limit caused a real short second write. Injected `ENOSPC` and a one-bit staging error also prevented publication. No disk was filled.
- Moving or replacing the destination before readback yielded an unconfirmed outcome. The first run incorrectly reported success for an identical-byte replacement at the final callback. Moving the final identity check after that barrier and checking size and change time caught the swap on retest. Both the moved output and newer occupant survived. No status guarantees continued ownership after verification.

**Limits** Locks are deterministic authority changes at syscall boundaries. No evidence here excludes a lock racing an in-flight syscall. Treat admitted I/O as potentially completed, invalidate further work and suppress private UI immediately. The parent can inspect its own fixture after a kill. An app that lost its grant cannot assume a result. After fresh authorization request explicit reselection and compare against protected operation and revision evidence. Distinguish matching bytes now from proof of who created the file. On an absent, changed or inaccessible result leave it unconfirmed. Never silently retry, unlink a destination, or promise retraction. Protected recovery records and actual process relaunch with renewed grants remain pending.
