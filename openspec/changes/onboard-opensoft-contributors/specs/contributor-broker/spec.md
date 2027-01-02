## ADDED Requirements

### Requirement: Accounts are linked by an administrator
Keycloak MUST accept a GitHub or Entra sign-in only when that account is already linked to an approved Keycloak user. Links MUST use the provider's permanent user ID. They MUST NOT be created from a matching email or username, or by the first sign-in of an unknown account.

#### Scenario: Email matches but the account is not linked
- **WHEN** an unlinked GitHub or Entra account has the same email as an approved user
- **THEN** Keycloak refuses the sign-in and creates no link

#### Scenario: GitHub username is reused
- **WHEN** another person takes over a contributor's former GitHub username
- **THEN** the sign-in does not reach the contributor's Keycloak user

### Requirement: Every sign-in method is equally strong
Each sign-in method MUST require a second factor, because any one of them gives the same access. An administrator MUST be able to turn off one method without removing the user or the other methods.

#### Scenario: Keycloak account has no second factor
- **WHEN** a user signs in to Keycloak directly and has not set up a second factor
- **THEN** no login is released until the second factor is set up

#### Scenario: One linked account is compromised
- **WHEN** an administrator removes that link and ends the user's sessions
- **THEN** that account no longer gives access and the user can still sign in another way

### Requirement: The broker finds the grant from the verified identity
The broker MUST verify the Keycloak token's signature, issuer, audience and expiry. It MUST map the token's issuer and subject to exactly one numeric GitHub ID through a binding that an administrator recorded, then use that ID to find the grant. It MUST NOT accept a GitHub ID, username or email supplied by the client.

#### Scenario: Entra sign-in reaches the GitHub grant
- **WHEN** a contributor signs in through Entra and their Keycloak user is bound to a granted GitHub ID
- **THEN** the broker uses that grant

#### Scenario: Binding is missing or duplicated
- **WHEN** a user has no binding, or two users are bound to the same GitHub ID
- **THEN** the broker releases nothing

#### Scenario: Client claims another GitHub ID
- **WHEN** a request contains another contributor's GitHub ID
- **THEN** the broker ignores it and uses the recorded binding

### Requirement: The broker releases only granted logins
The broker MUST check the grant on every request, and MUST release a login only for a profile in the contributor's active grant. Responses MUST NOT contain vault or secret names. The contributor MUST NOT be able to publish, change or refresh a stored login.

#### Scenario: Contributor asks for another person's profile
- **WHEN** a contributor requests a profile outside their grant
- **THEN** the broker refuses and records the refusal

#### Scenario: Contributor tries to save a login
- **WHEN** a contributor sends a login for publication
- **THEN** the broker refuses it

### Requirement: Individual subscription logins have their own mode
The broker MUST support an individual mode for subscription logins that renew themselves. In this mode it MUST release the complete login to the one contributor who has an active grant for it. It MUST NOT renew the login itself or release it to anyone else. The existing rules that stop shared modes from releasing renewable logins MUST stay unchanged.

#### Scenario: One contributor holds the grant
- **WHEN** the only contributor granted an individual login requests it
- **THEN** the broker releases the complete login

#### Scenario: Two contributors hold grants
- **WHEN** two active grants name the same individual login
- **THEN** the broker releases it to neither and alerts an administrator

#### Scenario: Shared profile contains a renewable login
- **WHEN** a profile in a shared mode holds a login that renews itself
- **THEN** the broker refuses it as it does today

### Requirement: An administrator approves each stored version
The broker MUST release only the Key Vault version that an administrator marked ready for that profile. A newer vault version MUST NOT be released until it is also marked ready.

#### Scenario: Backup was taken but not approved
- **WHEN** Key Vault holds a login that no administrator marked ready
- **THEN** the broker reports that the profile is not ready

### Requirement: The broker has minimal access and keeps an audit record
The broker MUST use its own workload or managed identity, limited to reading the secrets it serves. It MUST NOT use a person's Azure session. It MUST record the user, profile, catalog commit, stored version, action and result of each release, and MUST NOT record credentials or tokens.

#### Scenario: Broker identity is unavailable
- **WHEN** the broker cannot get its own Azure identity
- **THEN** it releases nothing and does not try another identity

### Requirement: The broker passes a security review before real use
The broker MUST pass a security review, and tests with made-up logins on the deployment that contributors will use, before it holds a real login. Contributors MUST reach it over HTTPS with request limits. Only the endpoints that contributors need MUST be reachable by them.

#### Scenario: Review is not complete
- **WHEN** the security review has open blocking findings
- **THEN** no real login is enabled and the pilot does not start
