# Windows-to-WSL Docker SSH

- [x] Implement an opt-in, scoped transport and read-only preflight.
- [x] Test the SSH-disabled path, port conflicts, key preservation and rerun.
- [x] Use the new Windows context to verify the native engine and Tools in Ubuntu WSL.

## Validation

- 27 prerequisite and 6 async setup tests passed.
- On disposable Ubuntu 26.04 WSL, ordinary setup and declining the option left
  SSH off. Opt-in brought up only the dedicated loopback service. The default
  SSH service and socket stayed disabled and inactive after package install.
- Windows Docker returned the expected Linux engine and the same healthy
  Tools container ID as local Docker. A non-Docker SSH command was refused.
- An occupied port was refused before privileged work. A repeat opt-in reused
  the running listener, pinned host key, dedicated identity, and context.
