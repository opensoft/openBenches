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
- If a cloudBench or 365Bench migration snapshot loses its migration files, for
  example after a storage move, setup now reports **Migration files missing**
  and offers **Space: Repair**. Repair checks the original files or a private
  backup pair against the live container and image, then saves a private
  verification record. It works while the bench is running and never starts,
  stops or changes it. Conflicting files are refused, and setup still blocks
  update and removal of the snapshot. See
  [the repair steps](https://github.com/opensoft/openBenches/blob/v1.6.2/docs/setup-script-ui.md).
- Linked Git worktrees under the home projects path stay usable after a bench
  container is recreated. When projects are mounted, nine benches now restore
  that path at startup: pyBench, cppBench, goBench, javaBench, rustBench,
  dotNetBench, flutterBench, gentecBench and simBench. An existing container
  gets the fix when it is recreated from the updated source.
- Profiles can import company profile metadata through openProfiler. Choose a
  company and press **P**, or run `compose-ai-profiles.py --openprofiler`. This
  is optional and needs a connection, access token and helper approved by a
  company administrator. Setup previews the selection and asks before writing.
  Import does not deliver credentials, grant provider access or switch a
  running session. See
  [the import guide](https://github.com/opensoft/openBenches/blob/v1.6.2/docs/openprofiler-catalog.md).

The release also includes the fixes already on main for Tools SSH-agent
handling, bench-home links, Wave shortcuts, public bench source compatibility,
OpenSpec and Spec Kit setup, and PostgreSQL 16 and Node 24/Corepack alignment.

Eleven of the twelve bench source revisions have advanced since v1.6.1; only
365Bench is unchanged. The nine benches with the worktree fix are pinned to the
revisions that contain it. All repository URLs are unchanged. The lockfile
records the exact Git revisions; it does not pin external package downloads.

The guided company-onboarding and credential-recovery work is not part of this
patch. Existing credentials, profiles, and running benches are not changed by
the release itself.

## Known limitations

- A bench with the worktree fix does not start if its home directory already has
  a `projects` path that is not the mounted projects directory. The container
  log reports the conflict, and the existing path is left alone. Copy out
  anything you need from that path before recreating the container, because
  recreating it discards files stored only inside the container.
- openProfiler import runs on Linux and WSL only. It has been tested offline
  with synthetic identities. Live testing with two companies is still pending
  and is tracked with the 1.8 integration in
  [#228](https://github.com/opensoft/openBenches/issues/228).

## Install after publication

Run this in Ubuntu or WSL to install from the exact published tag in a fresh
checkout. The command is not usable until `v1.6.2` is published.

```bash
curl -fsSL https://raw.githubusercontent.com/opensoft/openBenches/v1.6.2/bootstrap.sh -o openbenches-bootstrap.sh && bash openbenches-bootstrap.sh --branch v1.6.2 --directory "$HOME/Projects/openBenches-v1.6.2" --setup
```

## Qualification and publication

Follow the
[automated release procedure](https://github.com/opensoft/openBenches/blob/v1.6.2/docs/release-automation.md).
Ordinary CI and fixture results are not evidence for unexecuted native or live
suites. Before publication, the final main commit requires a successful full
release validation, including the required native/live and image gates, with
commit-bound evidence and cleanup verification. The approved, version-specific
native Arch exception is recorded as waived, not passed. The validated publisher
records the final evidence; these notes do not authorize publication. This
release also corrects where the publisher reads the validation summary, without
changing any gate.
