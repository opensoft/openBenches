# Contributor catalog

The contributor catalog lists which Claude and Codex profiles each contributor
may use and where their stored logins are. It is exported from a
company's private tenant registry and kept in its own **private** repository.

The catalog holds metadata only. It never contains a login, an email address or
any other registry data. openBenches is public, so a real catalog must never be
stored here. [The example](../config/contributor-catalog.example.json) is
synthetic.

A grant in the catalog says which profiles a person may use. By itself it gives
no access to a stored login.

## Tools

| Tool | Use |
| --- | --- |
| `scripts/export-contributor-catalog.py` | Creates `catalog.json` from a reviewed registry commit |
| `scripts/contributor_catalog.py` | Checks a catalog repository. Everything that reads a catalog uses this check. |

Both need only Python 3 and Git. They do not contact GitHub or Azure, and they
never read a stored login.

## Files in the catalog repository

Any file that is not in this list fails the check.

| File | Required | Content |
| --- | --- | --- |
| `catalog.json` | Yes | The catalog. Created by the export and never edited by hand. |
| `README.md` | No | Notes for administrators |
| `.github/CODEOWNERS` | No | Who must approve a change |
| `.github/workflows/catalog-check.yml` | No | Runs the check on each change |

The three optional files must be UTF-8 text of at most 64 KiB. They must not
contain an email address or anything that looks like a credential. The check
ignores the repository's own `.git` entry and rejects symbolic links.

`catalog.json` may be at most 1 MiB.

## Fields in `catalog.json`

Any field that is not in these tables fails the check, and so does a field that
appears twice in one object.

### Top level

| Field | Required | Value |
| --- | --- | --- |
| `schemaVersion` | Yes | `1` |
| `kind` | Yes | `workbenches-contributor-catalog` |
| `registryCommit` | Yes | Full commit ID of the tenant registry it was exported from |
| `vault` | Yes | One object, see below |
| `profiles` | Yes | List of objects, see below |
| `mappings` | Yes | List of objects, see below |
| `grants` | Yes | List of objects, see below |

### `vault`

| Field | Required | Value |
| --- | --- | --- |
| `tenantId` | Yes | Microsoft Entra tenant ID (UUID) |
| `subscriptionId` | Yes | Azure subscription ID (UUID) |
| `vaultName` | Yes | Key Vault name |
| `company` | Yes | Company tag on the vault's secrets |

### `profiles`

| Field | Required | Value |
| --- | --- | --- |
| `provider` | Yes | `claude` or `codex` |
| `name` | Yes | Profile name: lowercase letters, digits and hyphens |
| `family` | Yes | Profile family, in the same form as `name` |
| `aliases` | Yes | List of other names for the launcher. May be empty. |
| `status` | Yes | `active`, `planned`, `disabled` or `retired` |
| `credentialId` | Yes | The registry's stable ID for this login. Never an email address. |
| `credentialType` | Yes | `subscription` or `service-key` |
| `profilePath` | No | Relative folder for the profile. Setup uses `name` without it. |
| `shareable` | No | `true` lets several contributors use one service key. Not allowed for a subscription. |

### `mappings`

| Field | Required | Value |
| --- | --- | --- |
| `provider` | Yes | `claude` or `codex` |
| `profile` | Yes | Name of a profile in this catalog |
| `secretName` | Yes | `ai-credential-<provider>-<profile>` |
| `enabled` | Yes | `true` or `false` |

### `grants`

| Field | Required | Value |
| --- | --- | --- |
| `githubId` | Yes | The contributor's numeric GitHub user ID |
| `login` | Yes | The contributor's GitHub login, for display |
| `status` | Yes | `active` or `ended` |
| `profiles` | Yes | Object with `claude`, `codex` or both, each a list of full profile names. An ended grant's lists may be empty. |

## Rules across the catalog

- No two profiles share a `credentialId`. Within a provider, no name or alias is
  used twice, and no two profiles use the same folder.
- Every mapping names a profile in the catalog. A profile has at most one
  enabled mapping.
- An active grant names at least one profile. Each one must be in the catalog,
  be `active` and have an enabled mapping.
- Grants use full profile names. Wildcards are rejected.
- A GitHub ID or login appears in only one grant.
- A subscription belongs to one active grant only. So does a service key, unless
  it is marked `shareable`.

A catalog with another `schemaVersion` is reported as unsupported, with advice
to update openBenches. Its other fields are not checked.

## Mark a contributor in the tenant registry

The export reads only three places in the registry: `ai/source.json`,
`ai/vault/azure-key-vault.json` and `ai/grants/users/`. It includes a user's
grant file only if the file has a `catalog` object:

```json
{
  "version": 1,
  "user": "example-contributor",
  "catalog": {
    "githubId": 1000001,
    "status": "active"
  },
  "profiles": {
    "claude": ["team-001"],
    "openai": ["team-001"]
  }
}
```

- The registry calls Codex `openai`. The export writes it as `codex`.
- To find the numeric ID, run `gh api users/LOGIN --jq .id`.
- List full profile names. The export stops at a pattern such as `team-*`,
  because a pattern can also match profiles added later.
- When someone leaves, set `status` to `ended` and export again. Their profile
  lists may be kept or emptied. Ending a grant does not remove any other access
  they have, or a login they already downloaded.
- Grants without a `catalog` object, such as an administrator's own, are left
  out.
- To let several contributors use one service key, set `shareable` to `true` in
  the `authentication` object of its registry profile.

The export sets `credentialType` from the registry's `authentication.type`:
`subscription_oauth` and `workspace_access_token` are a `subscription`, and
`api_key` and `service_account` are a `service-key`. Any other type stops it.

## Export

Merge the registry change first. The export accepts only commits made on the
registry's approved branch itself, such as a merge, and not the commits inside a
merged pull request. It reads them from Git, so local edits are never included.

```bash
git -C REGISTRY fetch origin main
```

```bash
python3 scripts/export-contributor-catalog.py --registry REGISTRY --commit FULL_COMMIT_ID --output CATALOG
```

`REGISTRY` is a checkout of the tenant registry and `CATALOG` is a checkout of
the private catalog repository. Use `--approved-ref` if the approved branch is
not `origin/main`.

The export copies only the profiles named in active grants, and only the fields
listed above. It checks the whole catalog repository before it writes. If
anything is wrong, it lists the problems and leaves `catalog.json` as it was.
The same commit always produces the same file.

## Check

```bash
python3 scripts/contributor_catalog.py CATALOG
```

The command exits with `0` when the catalog is valid and `1` when it is not. It
lists every problem by its place, such as `grants[0].profiles.claude[1]`, and
never repeats a profile name, ID or other value from the catalog. An unknown file
or field is shown by name only when that name looks plain.

In the catalog repository's review, run the check from openBenches at a full
commit ID, not from a branch. A later change in openBenches then cannot alter a
review until an administrator moves that commit ID.
