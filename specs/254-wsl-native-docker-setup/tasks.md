# Verification tasks

- [x] Detect a Windows-only shim and wire the native Ubuntu install action.
- [x] Test missing, stopped, inaccessible, healthy, and configured engines.
- [x] Verify clean Ubuntu WSL setup through native Docker and healthy Tools;
      rerun without reinstalling or replacing the engine.

## Validation

- Workstation prerequisite suite: 25 passed; async setup suite: 6 passed.
- Clean Ubuntu 26.04 WSL 2: inherited Windows launcher, no native service.
  Setup offered Install, installed the Ubuntu Docker packages, started the
  service, and requested Docker group consent. After a fresh login, setup
  started Tools without elevation and showed Tools Up. A second run kept the
  same Docker daemon and healthy Tools container.
