# Implementation plan

Extend the Bash prerequisite and readiness functions already used by both
setup entry paths. Use the configured Ubuntu package repositories on the
explicit native path, preserve the Desktop option, and verify the same
Docker context used to start Tools. Do not touch other distros or releases.

Qualify with mocked boundary regressions and the actual setup screen on
a disposable Ubuntu 26.04 WSL distro.
