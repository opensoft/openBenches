# Device registry continuity (#251)

Run `python3 -I -B -m unittest discover -s qa/device_fixture` from the
1.7 worktree. Only the local broker registry is exercised. Each test uses
temporary SQLite storage, synthetic identities and public-key placeholders.

These checks cover registration, requests, direction, owner and membership
boundaries, revocation and renewal after reopening the registry. Reopening
SQLite is not a workstation reboot. Neither the sync payload nor its lease
proves actual SSH connectivity or offline enforcement.

Still required separately: hosted device-ssh, live HTTPS/OIDC, a reboot
and client matrix (Linux, macOS, WSL), the eight protected device-live cases
and independent cleanup on the exact candidate. No live results are written.
