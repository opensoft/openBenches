## ADDED Requirements

### Requirement: Exercise device trust without live access
The fixture SHALL exercise persisted directional grants and context isolation
without connecting to a service or producing release evidence.

#### Scenario: A destination grants a request
- **WHEN** the registry is reopened after an approval
- **THEN** the destination renews only the approved source, never its reverse or a different context

#### Scenario: Access is withdrawn
- **WHEN** the destination revokes the grant and the registry reopens
- **THEN** subsequent syncs do not authorize that source
