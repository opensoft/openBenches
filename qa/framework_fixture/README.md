# Release planning on the 1.7 line

This branch carries the release manifest and Python validation, preflight,
planning and watchdog code from OpenBenches 34b7ca3e. The candidate supplies
its own version, source lock and test files. Wave uses this line's native
`bench-statuses` interface; its fixture supplies disposable settings, a fake
inventory and a controlled executable path. The 1.7 catalog omits rustBench;
its existing widgets are left alone. Setup is not changed.

Preflight checks serial capabilities, not simultaneous capacity. It requires
an explicit idle signal. Evidence with duplicate JSON fields or a non-integer
schema version is rejected, even if the other fields look successful.

From a clean 1.7 checkout:

```sh
python3 -B scripts/release-validation.py plan --mode release --commit "$(git rev-parse HEAD)" --ref release/1.7.0
python3 -I -B -m unittest discover -s qa/framework_fixture
python3 -I -B devcontainer.test/test-wave-widget-sync.py
```

Expect 13 hosted suites and six external suites (46 external cases). Native
Arch, device SSH and live device trust are required. The development version
and 1.7.0 have the same selection. Neither successful planning nor synthetic
reports satisfy any release gate. The PR check runs on hosted Linux only,
uses no QA credentials and has no publication, runner or dispatch step.

For the #349 offline handoff, run the trusted planner from #351 against
this checkout and its exact commit, using the version from this checkout.
Pass its JSON to codeXfactory's offline simulator, not to the evidence gate.
After integration, recheck against trusted main before freezing the release;
the official workflow and protected qualification remain separate.
