## ADDED Requirements

### Requirement: Model disposable Arch worker qualification
The offline model SHALL reject unsuitable hosts and incomplete case sets,
and SHALL NOT register a runner or treat a simulation as native acceptance.

#### Scenario: Reuse after cleanup
- **WHEN** two private allocations finish
- **THEN** their reset IDs, keys and disks differ and the golden image is unchanged

#### Scenario: Incomplete or interrupted run
- **WHEN** a case fails, times out or is cancelled
- **THEN** attempt cleanup and do not report success or reuse a dirty allocation
