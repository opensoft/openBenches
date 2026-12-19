# One PR: offline contract

- [x] T001 Define native Arch fixture constraints and exact manifest cases.
- [x] T002 Simulate both backends including interrupted runs and cleanup.
- [x] T003 Run offline regressions and record remaining host checks.
- [x] T004 Require allocation-bound native guest facts before any case; test refusals and disposal.
  files: qa/arch_fixture/
  verify: python3 -I -B -m unittest discover -s qa/arch_fixture
