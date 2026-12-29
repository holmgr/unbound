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
