## ADDED Requirements

### Requirement: Native Docker on Ubuntu WSL

On supported Ubuntu WSL 2 with an unused local default Docker target, setup
SHALL offer Install when no engine is available, including when only a
Windows Docker Desktop shim is discoverable.

#### Scenario: Clean Ubuntu WSL installation

- **WHEN** the user chooses the native installation
- **THEN** setup installs and starts the engine only in the current Ubuntu
  distro, asks before granting local Docker group access, and starts Tools
  only after the ordinary setup user can reach the Linux engine.

#### Scenario: Configured or healthy Docker engine

- **WHEN** an existing engine is reachable or a different context is selected
- **THEN** setup does not install or start a replacement engine automatically.
