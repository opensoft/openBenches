## ADDED Requirements

### Requirement: Plan and simulate release rehearsals
The planner SHALL select from an immutable local candidate using the existing
release policy. Simulations SHALL NOT issue release evidence or start workers.

#### Scenario: Exact waiver
- **WHEN** the unchanged policy is evaluated for 1.6.2 and 1.7.0
- **THEN** only the former omits native Arch and the latter adds both device suites

#### Scenario: Failed recovery
- **WHEN** consent expires or the controller disappears
- **THEN** require independent cleanup before permitting another allocation

#### Scenario: Stale readback
- **WHEN** a previous worker or attempt reports a clean station, or only power is known
- **THEN** keep the new allocation blocked until a fresh, matching observation accounts for all residue
