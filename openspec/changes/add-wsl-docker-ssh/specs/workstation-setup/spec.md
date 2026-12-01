## ADDED Requirements

### Requirement: Optional Windows-to-WSL Docker access

The installer SHALL offer an explicit opt-in for SSH between Windows and the
selected Ubuntu WSL distro. Normal setup SHALL work without an SSH server.

#### Scenario: Opt-in on a supported distro

- **WHEN** Windows has Docker and OpenSSH clients and the selected WSL user can use native Docker
- **THEN** setup creates a dedicated loopback-only Docker SSH listener and context
- **AND** the listener accepts only its dedicated key and the Docker transport command
- **AND** setup verifies the host key and Windows can query the selected engine.

#### Scenario: Existing config or port conflict

- **WHEN** a listener, SSH alias, or Docker context conflicts with the requested settings
- **THEN** setup SHALL refuse to take it over or replace keys or working configuration.
