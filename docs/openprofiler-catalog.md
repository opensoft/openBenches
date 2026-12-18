# Company profile import with openProfiler

This optional Linux and WSL path is for the openBenches 1.8 metadata integration in [#228](https://github.com/opensoft/openBenches/issues/228). Personal setup, explicit local composition and running provider homes stay independent.

## Connect a company

Use an administrator-approved openProfiler service with [the catalog routes enabled](https://github.com/opensoft/openProfiler-code/blob/1709eab46a90974275eeaae384b71a37a380bb50/crates/open-profiler-account-status/README.md#company-profiles-for-openbenches). Ask your identity administrator for a company user connection with a dedicated catalog audience and a verified GitHub link. The trusted identity provider supplies the short-lived token through a private file. Existing GitHub, status-service and provider logins cannot stand in for this audience.

Install the [local planner](https://github.com/opensoft/openProfiler-code/blob/f6ebe922e78524e9caa140be10ff8ccaf4178823/crates/open-profiler-catalog/README.md) from reviewed source `f6ebe922e78524e9caa140be10ff8ccaf4178823`. The administrator supplies the approved SHA-256 for your platform through an independent release channel. Use an executable owned by your user or root with no group or other write permission. The client verifies the opened file and executes that same descriptor. No floating download or desktop installation is needed.

Place the private connection at `$XDG_CONFIG_HOME/workbenches/identities/<local-company-id>/openprofiler.json`. Configuration defaults to `~/.config`. Use the existing company directory created by Profiles. Keep both files user-owned and mode 0600. Use actual absolute paths for the helper and token file. Never put token values in the connection, arguments or Git.

```json
{
  "company": "example",
  "service_origin": "https://profiles.example.invalid",
  "token_file": "<absolute path to the dedicated catalog access token>",
  "helper": "<absolute path to openprofiler-catalog-local>",
  "helper_sha256": "<approved lowercase SHA-256 for this build>"
}
```

## Review and import

Open **Profiles**, choose the company and press **P** for openProfiler. Pick profile IDs from the scoped list. Check the provider counts, names, aliases, destinations and conflicts. Answer **y** to import non-conflicting metadata or press Enter to cancel. The signed-in subject and verified numeric GitHub link come from the company service. A typed login or email grants no access.

The composer supports the same flow. List authorized profiles with the first command. The second previews a selection without writing. Omit `--check` for an attended confirmation.

```sh
python3 scripts/compose-ai-profiles.py --openprofiler "$COMPANY_CONNECTION" --check
python3 scripts/compose-ai-profiles.py --openprofiler "$COMPANY_CONNECTION" --select engineering --check
```

The helper reads current and legacy manifests, checks local homes and writes only the shared openProfiler managed registry under the config directory. Destinations must start with `managed/`. Custom manifest overrides stop import. A conflict preserves the existing profile. On interruption or an uncertain response, review the same selection again. Already committed records converge without duplicates.

Refresh the connection after a 401. Check verified membership after a 403. Refresh and review again on a changed catalog or stale decision. A failed company request never falls back to a local clone. A new entry stays credential pending. Import grants no provider access and does not switch a running session. Credential delivery and managed launch admission remain separate qualification gates.
