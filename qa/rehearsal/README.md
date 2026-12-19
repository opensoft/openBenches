# Offline rehearsal planner (#349)

Run this file from a **trusted automation checkout**. The candidate is a local
repository, not an executable or a branch name. For a 1.6.2 checkout at HEAD:

```sh
python3 -I -B qa/rehearsal/planner.py . "$(git rev-parse HEAD)" 1.6.2
python3 -I -B -m unittest discover -s qa/rehearsal
```

The planner reads the committed VERSION, lock and manifest blobs, not working
files. It refuses symbolic links, a mismatched version, unsupported release
lines and non-commit inputs. Git transport and replacement objects are
disabled for those reads. The trusted release policy selects applicable
suites, case identifiers, worker labels and exact-version exceptions; candidate
commands are never loaded as code or run. Review the candidate separately:
a digest identifies bytes, not approval of a candidate's policy.

The simulation binds a canonical plan digest and three fixture SHA-256 pins
(controller, worker and image). Station models **only** the external sequence;
hosted suites appear in the plan, not the worker queue. An exclusive reservation
in one simulation instance covers boot, ordered results, consent checkpoints
and cleanup. A missed deadline, operator refusal, pin drift or explicit abort
requires disposal. A separate fixture observation must report no leftovers
and a restored worker before the next attempt. In this fixture the baseline
is stopped. Polling models controller loss and unanswered prompts. The
cleanup request binds the attempt, pins and a per-disposal in-memory challenge.
The observer has to report power, temporary access, credentials, registration
and disposable state within 60 simulated seconds of its reading. A failed
inspection requires a new challenge and a new reading. This does
not implement a durable watchdog or authenticate an observer.

The test with two Git commits
exercises the same policy for 1.6.2 and a synthetic 1.7.0.

There is no dispatcher, durable lock, signing service, authenticated approval,
notification delivery, VM control or credential access here. An injected
clock, consent decision and cleanup observations are **test inputs**, not
proof. The output is never publishable; no release gate consumes it. Live
adoption still needs independently verified inventory, authenticated consent,
crash recovery, a separately authorized rehearsal and protected acceptance.
