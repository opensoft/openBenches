## Context

A rehearsal should identify the exact inputs that select suites. An old run
or a notification must not allow a different attempt to proceed.

## Decisions

Read only the version, lock and manifest from a local Git commit with trusted
planner code. Bind the plan to those bytes and exercise exclusive reservation,
consent and cleanup through a deterministic, in-memory worker model.

## Risks / Trade-offs

This is an offline contract, not proof of a working host. Keep operational
adapters, secrets, dispatch and release gates outside this change.
