# Issue 21 · Publication review

## 29 December 2026 · M4 · Private repository

Reviewed local `1a33993bb67d5578cc512df58f30151d9ec72919` on top of GitHub main `02789ea`. A fresh single-branch clone with no build products passed `scripts/test` on Xcode 27.3 (27C47). The Debug build, harness checks, 435 core, 153 rendering and four scene tests, and driver discovery and replay passed. The checkout stayed clean. No app installation or distribution.

**History and metadata.** A temporary repository contained the local branch and all advertised GitHub refs. Compared the fetched remote refs against `git ls-remote --refs` for heads, tags and pull requests. The 15 heads, 14 PR refs and zero tags matched. Gitleaks 8.30.1, checked against the official release digest, reported no leaks across 687 commits, their messages or the 546 files exported by `git archive`. From the isolated review directory, the scanner commands were

```sh
set -o pipefail
gitleaks git --log-opts='--all --full-history --root -m' --redact=100 --ignore-gitleaks-allow history
git -C history log --all --format='%B' | gitleaks stdin --redact=100 --ignore-gitleaks-allow
gitleaks dir --redact=100 --ignore-gitleaks-allow checkoutfiles
```

Screened 2,493 historical blobs, paths, refs, commit messages and identities for personal metadata, including the evidence logs. Reviewed matches against synthetic tests, PDF streams and project configuration. The owner accepted the author email in [#19](https://github.com/holmgr/unbound-pages/issues/19). No additional disclosure was identified by these checks.

**Hosted material.** Screened 57 issue and PR descriptions, five comments and the available Actions logs with local redacted scans and metadata checks. Of 47 runs, six were skipped. The other runs had 42 attempts including a rerun, with 23 nonempty and 19 empty log archives. No stored artifacts or releases were listed. Visually reviewed all 24 images in #42 and checked their metadata. They showed ordinary synthetic examples. No private captures or raw logs are included here.

**GitHub controls.** Only the owner was listed. The wiki and Discussions were off. Verified collaborator-only PR creation, a read-only default token without PR approval, full SHA enforcement and an external allowlist containing only the checkout SHA used in all six steps. It matched the official v6 ref. All steps disable persisted credentials. Verify the policy in an actual hosted run before considering CI confirmed. When changing the checkout pin, update the allowlist too.

**Pending.** Check collaborator-only issue creation in the signed-in settings page before publication. Branch protection and rulesets were unavailable on the current private plan, fork workflow approval was rejected for private repositories and the private reporting endpoint was unavailable. Recheck those controls, secret scanning and push protection at publication. Keep the [hosted migration](../../TESTING.md#hosted-cutover) separate. Repeat the clean build, privacy review of changes and ref scan on the exact merged candidate. Obtain explicit owner approval before changing visibility.
