## ADDED Requirements

### Requirement: Developer specification tools use stable releases
The developer base SHALL install exact stable releases of OpenSpec and Spec Kit and verify their command output during the build.

#### Scenario: A developer image is rebuilt
- **WHEN** a developer bench inherits a freshly built developer base
- **THEN** both CLI versions match the base pins for the bench user

#### Scenario: An installation fails or drifts
- **WHEN** either CLI fails to run or reports an unexpected version
- **THEN** the developer base build fails
