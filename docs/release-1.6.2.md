# v1.6.2 — Windows/WSL setup and bench recovery

## What changed

- On supported Ubuntu WSL distributions, setup offers **Install** when native
  Docker is missing. It distinguishes a missing engine from a stopped daemon
  or a shell that cannot access Docker, so users can get the Tools container
  running without guessing which prerequisite is missing.
- Windows tools can opt in to Docker over SSH by running
  `bash ./setup.sh --docker-ssh` as the ordinary user in the target Ubuntu
  distribution. Setup can install OpenSSH and create a dedicated loopback-only
  listener and Windows Docker context. It pins the host key and authorizes the
  dedicated key for Docker transport only. The key grants control of the
  selected Docker engine; regular setup does not enable this transport.
- Setup includes a symbol legend and explains why a row cannot be selected.
- Bench setup allows up to 50 minutes for a cold build and launch check. Setup
  reports its own build deadline separately from a network timeout.
- For recognized stopped cloudBench and 365Bench migration snapshots, setup can
  verify ownership and record recovery without starting or replacing the
  container, changing mounts or volumes, or deleting the rollback image.
  A container owned by another installation is not adopted.

The release also includes the fixes already on main for Tools SSH-agent
handling, bench-home links, Wave shortcuts, public bench source compatibility,
OpenSpec and Spec Kit setup, and PostgreSQL 16 and Node 24/Corepack alignment.
All twelve bench source revisions and repository URLs are carried forward
unchanged from the reviewed main checkout. The lockfile records those exact
Git revisions; it does not pin external package downloads.

The guided company-onboarding and credential-recovery work is not part of this
patch. Existing credentials, profiles, and running benches are not changed by
the release itself.

## Install after publication

Run this in Ubuntu or WSL to install from the exact published tag in a fresh
checkout. The command is not usable until `v1.6.2` is published.

```bash
curl -fsSL https://raw.githubusercontent.com/opensoft/openBenches/v1.6.2/bootstrap.sh -o openbenches-bootstrap.sh && bash openbenches-bootstrap.sh --branch v1.6.2 --directory "$HOME/Projects/openBenches-v1.6.2" --setup
```

## Qualification and publication

Follow the [automated release procedure](release-automation.md). Ordinary CI
and fixture results are not evidence for unexecuted native or live suites.
Before publication, the final main commit requires a successful full release
validation, including the required native/live and image gates, with
commit-bound evidence and cleanup verification. The approved, version-specific
native Arch exception is recorded as waived, not passed. The validated publisher
records the final evidence; these notes do not authorize publication.
