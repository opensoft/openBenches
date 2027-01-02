# Offline implementation plan

Read only the version, lock and manifest from a local Git commit with trusted
planner code. Bind the plan to those bytes and exercise exclusive reservation,
consent and cleanup through a deterministic, in-memory worker model.

Use standard-library Python and local fixtures. Check failure modes and verify
the diff contains no changes to existing release files or live tooling.
