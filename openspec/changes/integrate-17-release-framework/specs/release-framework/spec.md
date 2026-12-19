## ADDED Requirements

### Requirement: Plan the actual 1.7 line offline
The framework SHALL use the candidate commit and version, retain both device
suites and native Arch, and refuse stale, incomplete or wrong-attempt evidence.

#### Scenario: Plan from the development branch
- **WHEN** a clean 1.7 commit is planned for release
- **THEN** all applicable suites are selected without inheriting an earlier waiver

#### Scenario: Fixtures are not acceptance
- **WHEN** only hosted fixtures pass
- **THEN** the release remains blocked and no protected worker is dispatched
