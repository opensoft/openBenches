# One PR: offline contract

- [x] T001 Bind a non-executing plan to candidate inputs and test version boundaries.
- [x] T002 Model reservation, consent, recovery and cleanup without external effects.
- [x] T003 Run offline regressions and record limits.
- [x] T004 Exercise controller loss, expiry and independent, attempt-bound cleanup observations.
  files: qa/rehearsal/
  verify: python3 -I -B -m unittest discover -s qa/rehearsal
