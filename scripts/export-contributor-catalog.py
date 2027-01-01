#!/usr/bin/env python3
"""Export a contributor catalog from one reviewed commit of a tenant registry.

The format and the registry rules are in docs/contributor-catalog.md. The
registry is read from Git, never from its working tree, and catalog.json is
written only when the whole catalog repository passes the catalog check.
"""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile
from typing import Any

import contributor_catalog as catalog_check


SOURCE = "ai/source.json"
VAULT = "ai/vault/azure-key-vault.json"
GRANTS = "ai/grants/users"
SOURCE_KIND = "workbenches-ai-profile-source"
# Registry provider -> catalog provider. The registry calls Codex "openai".
PROVIDERS = {"claude": "claude", "openai": "codex"}
OTHER_PROVIDERS = {"gemini", "grok", "glm"}  # known to compose-ai-profiles.py, never exported
CREDENTIAL_TYPES = {
    "subscription_oauth": "subscription",
    "workspace_access_token": "subscription",
    "api_key": "service-key",
    "service_account": "service-key",
}
COPIED = ("name", "family", "aliases", "status", "credentialId", "profilePath")
# These only choose config files. Any other GIT_* variable could point Git at
# another repository, index or object store, so none of them is passed on.
KEPT_GIT_VARIABLES = {"GIT_CONFIG_GLOBAL", "GIT_CONFIG_NOSYSTEM"}
KEY = re.compile(r"[a-z][a-z0-9-]{0,39}")
PLACE = re.compile(r"(?:profiles|mappings|grants)\[\d+\]")
HIDDEN = "(name not shown)"


class ExportError(Exception):
    """The export stopped; .problems lists what was found."""

    def __init__(self, problems: list[str]):
        super().__init__("\n".join(problems))
        self.problems = list(problems)


class Refused(ValueError):
    """JSON that parses but cannot be read without guessing."""


def safe(value: Any, pattern: re.Pattern) -> bool:
    """True for a value that passes its own rule and may be repeated in a message."""
    return (isinstance(value, str) and pattern.fullmatch(value) is not None
            and not any(leak.search(value) for leak, _ in catalog_check.LEAKS))


def grant_label(name: str) -> str:
    return f"{GRANTS}/{name if safe(name[:-len('.json')], catalog_check.LOGIN) else HIDDEN}"


def pairs(items: list[tuple[str, Any]]) -> dict[str, Any]:
    if len({key for key, _ in items}) < len(items):
        raise Refused("a field appears twice in one object")
    return dict(items)


def constant(_text: str) -> Any:
    raise Refused("NaN and Infinity are not allowed")


def git(registry: pathlib.Path, *arguments: str) -> bytes | None:
    """Run one read-only Git command in the registry; return None if Git fails."""
    environment = {name: value for name, value in os.environ.items()
                   if not name.startswith("GIT_") or name in KEPT_GIT_VARIABLES}
    try:
        result = subprocess.run(["git", "--no-replace-objects", "-C", str(registry), *arguments],
                                capture_output=True, env=environment, timeout=120, check=False)
    except (OSError, subprocess.TimeoutExpired):
        raise ExportError(["Git could not be run"]) from None
    return result.stdout if result.returncode == 0 else None


def check_history(registry: pathlib.Path, commit: str, approved_ref: str) -> None:
    top = git(registry, "rev-parse", "--show-toplevel")
    if top is None or pathlib.Path(os.fsdecode(top.rstrip(b"\n"))).resolve() != registry.resolve():
        raise ExportError(["--registry: not the top folder of a Git checkout"])
    found = git(registry, "rev-parse", "--verify", "--quiet", f"{commit}^{{commit}}")
    if found is None or found.decode().strip() != commit:
        raise ExportError([f"commit {commit[:12]} is not in the registry checkout; fetch the approved branch first"])
    ref = git(registry, "rev-parse", "--verify", "--quiet", "--symbolic-full-name", approved_ref)
    ref_name = ref.decode("utf-8", "replace").strip() if ref else ""
    if not ref_name.startswith("refs/"):
        raise ExportError(["--approved-ref: no such branch in the registry checkout"])
    history = git(registry, "rev-list", "--first-parent", ref_name, "--")
    if history is None or commit not in history.decode().split():
        raise ExportError([f"commit {commit[:12]} is not in the first-parent history of the approved branch; "
                           "merge the registry change first, then fetch it"])


def read_json(registry: pathlib.Path, spec: str, label: str, problems: list[str]) -> dict[str, Any] | None:
    data = git(registry, "cat-file", "blob", spec)
    if data is None:
        problems.append(f"{label}: not found in the commit, or not a file")
        return None
    try:
        value = json.loads(data.decode("utf-8"), object_pairs_hook=pairs, parse_constant=constant)
    except json.JSONDecodeError as error:
        problems.append(f"{label}: not valid JSON at line {error.lineno} column {error.colno}")
    except Refused as error:
        problems.append(f"{label}: {error}")
    except (ValueError, RecursionError):  # bad UTF-8, a huge number, deep nesting
        problems.append(f"{label}: not valid JSON")
    else:
        if isinstance(value, dict):
            return value
        problems.append(f"{label}: must contain one JSON object")
    return None


def read_grants(registry: pathlib.Path, commit: str, problems: list[str]) -> tuple[list, int]:
    """Return the marked grants as (label, grant) and the number left out as unmarked."""
    listing = git(registry, "ls-tree", "-z", f"{commit}:{GRANTS}")
    if listing is None:
        problems.append(f"{GRANTS}: not found in the commit, or not a folder")
        return [], 0
    marked, unmarked = [], 0
    for record in listing.split(b"\0"):
        details, _, raw_name = record.partition(b"\t")
        name = raw_name.decode("utf-8", "surrogateescape")
        if not name.endswith(".json"):
            continue
        mode, kind, object_id = details.decode().split()
        label = grant_label(name)
        if mode not in ("100644", "100755") or kind != "blob":
            problems.append(f"{label}: not a regular file")
            continue
        grant = read_json(registry, object_id, label, problems)
        if grant is None:
            continue  # unreadable, so whether it is marked is unknown
        if type(grant.get("version")) is not int or grant["version"] != 1:
            problems.append(f"{label}: version must be 1")
            continue
        if grant.get("user") != name[:-len(".json")]:
            problems.append(f"{label}: user must be the file name without .json")
        if "catalog" not in grant:
            unmarked += 1
        elif check_marked(label, grant, problems):
            marked.append((label, grant))
    return marked, unmarked


def check_marked(label: str, grant: dict[str, Any], problems: list[str]) -> bool:
    before = len(problems)
    marker = grant["catalog"]
    if not isinstance(marker, dict) or set(marker) != {"githubId", "status"}:
        problems.append(f"{label} catalog: must be an object with exactly githubId and status")
    else:
        if type(marker["githubId"]) is not int or marker["githubId"] <= 0:
            problems.append(f"{label} catalog.githubId: must be the numeric GitHub user ID "
                            "(gh api users/LOGIN --jq .id)")
        if marker["status"] not in ("active", "ended"):
            problems.append(f"{label} catalog.status: must be active or ended")
    chosen = grant.get("profiles")
    if not isinstance(chosen, dict):
        problems.append(f"{label} profiles: must be an object")
        return False
    for key, names in chosen.items():
        where = f"{label} profiles.{key if safe(key, KEY) else HIDDEN}"
        if key == "codex":
            problems.append(f"{where}: the registry calls Codex openai; list Codex profiles under openai")
        elif key not in PROVIDERS and key not in OTHER_PROVIDERS:
            problems.append(f"{where}: not a provider the registry knows")
        elif not isinstance(names, list):
            problems.append(f"{where}: must be a list of full profile names")
        elif key in OTHER_PROVIDERS:
            if names:
                problems.append(f"{where}: only claude and openai profiles can be in the catalog")
        else:
            for index, name in enumerate(names):
                if isinstance(name, str) and any(mark in name for mark in "*?["):
                    problems.append(f"{where}[{index}]: wildcards are not allowed; list full profile names")
                elif not safe(name, catalog_check.NAME):
                    problems.append(f"{where}[{index}]: must be a full profile name")
    return len(problems) == before


def registry_profiles(source: dict[str, Any], problems: list[str]) -> dict[tuple[str, str], tuple[str, dict]]:
    if type(source.get("version")) is not int or source["version"] != 1 or source.get("kind") != SOURCE_KIND:
        problems.append(f"{SOURCE}: must be version 1 of {SOURCE_KIND}")
        return {}
    profiles = source.get("profiles")
    if not isinstance(profiles, dict):
        problems.append(f"{SOURCE} profiles: must be an object")
        return {}
    found: dict[tuple[str, str], tuple[str, dict]] = {}
    for provider in PROVIDERS:
        listed = profiles.get(provider, [])
        if not isinstance(listed, list):
            problems.append(f"{SOURCE} profiles.{provider}: must be a list")
            continue
        for index, profile in enumerate(listed):
            place = f"{SOURCE} profiles.{provider}[{index}]"
            if not isinstance(profile, dict) or not isinstance(profile.get("name"), str):
                problems.append(f"{place}: must be an object with a name")
            elif (provider, profile["name"]) in found:
                problems.append(f"{place}: has the same name as {found[(provider, profile['name'])][0]}")
            else:
                found[(provider, profile["name"])] = (place, profile)
    return found


def vault_entries(vault: dict[str, Any], problems: list[str]) -> list[tuple[str, dict]]:
    if type(vault.get("schemaVersion")) is not int or vault["schemaVersion"] != 1:
        problems.append(f"{VAULT}: schemaVersion must be 1")
        return []
    if not isinstance(vault.get("vaultName"), str):
        problems.append(f"{VAULT} vaultName: must be the Key Vault name")
    entries = vault.get("entries")
    if not isinstance(entries, list):
        problems.append(f"{VAULT} entries: must be a list")
        return []
    problems.extend(f"{VAULT} entries[{index}]: must be an object"
                    for index, entry in enumerate(entries) if not isinstance(entry, dict))
    return [(f"{VAULT} entries[{index}]", entry) for index, entry in enumerate(entries) if isinstance(entry, dict)]


def catalog_profile(provider: str, place: str, profile: dict[str, Any], problems: list[str]) -> dict[str, Any]:
    authentication = profile.get("authentication")
    if not isinstance(authentication, dict):
        problems.append(f"{place} authentication: must be an object")
        authentication = {}
    kind = authentication.get("type")
    credential_type = CREDENTIAL_TYPES.get(kind) if isinstance(kind, str) else None
    if credential_type is None:
        problems.append(f"{place} authentication.type: must be one of {', '.join(CREDENTIAL_TYPES)}")
    result = {field: profile[field] for field in COPIED if field in profile}
    result.update(provider=PROVIDERS[provider], credentialType=credential_type)
    if "shareable" in authentication:
        if authentication["shareable"] is True and credential_type == "service-key":
            result["shareable"] = True
        else:
            problems.append(f"{place} authentication.shareable: may only be true, and only for a service key")
    return {field: result[field] for field in catalog_check.FIELDS["profiles"] if field in result}


def catalog_mapping(provider: str, name: str, place: str, granted_at: str, profile: dict[str, Any], entries: list,
                    vault_name: str, problems: list[str]) -> tuple[str, dict[str, Any]]:
    """Return the one usable vault mapping of a profile and where it came from.

    A mapping belongs to a profile by runtime provider and name. Only enabled
    ones count, so a disabled entry kept from an earlier login is ignored.
    """
    runtime = PROVIDERS[provider]
    secret = f"ai-credential-{runtime}-{name}"
    enabled = [(where, entry) for where, entry in entries if entry.get("provider") == runtime
               and entry.get("profile") == name and entry.get("enabled") is True]
    if not enabled:
        problems.append(f"{granted_at}: this profile has no enabled mapping in {VAULT}")
        return VAULT, {}
    if len(enabled) > 1:
        problems.append(f"{enabled[1][0]}: a second enabled mapping for the same {runtime} profile; "
                        f"the first is at {enabled[0][0]}")
    where, entry = enabled[0]
    credential_id = profile.get("credentialId")
    for agrees, message in (
        (entry.get("lifecycle") == "active", "lifecycle must be active"),
        (entry.get("registryProvider") == provider, f"registryProvider must be {provider}"),
        (isinstance(credential_id, str) and entry.get("credentialId") == credential_id,
         f"credentialId must equal the one at {place}"),
        (entry.get("secretName") == secret, "secretName must be ai-credential-<provider>-<profile>"),
    ):
        if not agrees:
            problems.append(f"{where}: {message}")
    authentication = profile.get("authentication")
    if isinstance(authentication, dict) and \
            authentication.get("credentialRef") != f"azure-key-vault://{vault_name}/{secret}":
        problems.append(f"{place} authentication.credentialRef: must be "
                        "azure-key-vault://<vaultName>/ai-credential-<provider>-<profile>")
    return where, {"provider": runtime, "profile": name, "secretName": secret, "enabled": True}


def export(registry: pathlib.Path, commit: str, approved_ref: str) -> tuple[dict, dict[str, str], int]:
    """Return the catalog, where each of its items came from, and the number of unmarked grants."""
    check_history(registry, commit, approved_ref)
    problems: list[str] = []
    source = read_json(registry, f"{commit}:{SOURCE}", SOURCE, problems)
    vault = read_json(registry, f"{commit}:{VAULT}", VAULT, problems)
    grants, unmarked = read_grants(registry, commit, problems)
    if problems:
        raise ExportError(problems)
    if not grants:
        raise ExportError([f"{GRANTS}: no grant has a catalog object; mark the contributors' grants first"])
    found = registry_profiles(source, problems)
    entries = vault_entries(vault, problems)
    if problems:
        raise ExportError(problems)
    # Only active grants add profiles. A name may be a value pasted by mistake, so
    # messages give a place, such as the first grant that names it, never the name.
    granted: dict[tuple[str, str], str] = {}
    for label, grant in grants:
        if grant["catalog"]["status"] == "active":
            for provider in PROVIDERS:
                for index, name in enumerate(grant["profiles"].get(provider, [])):
                    granted.setdefault((provider, name), f"{label} profiles.{provider}[{index}]")
    profiles, mappings = [], []
    for (provider, name), granted_at in sorted(granted.items()):
        if (provider, name) not in found:
            problems.append(f"{granted_at}: there is no {provider} profile with this name in {SOURCE}")
            continue
        place, profile = found[(provider, name)]
        profiles.append((place, catalog_profile(provider, place, profile, problems)))
        mappings.append(catalog_mapping(provider, name, place, granted_at, profile, entries, vault["vaultName"],
                                        problems))
    if problems:
        raise ExportError(problems)
    # Both lists, even empty: an ended grant may list no profiles, and the check rejects an empty object.
    records = [(label, {
        "githubId": grant["catalog"]["githubId"],
        "login": grant["user"],
        "status": grant["catalog"]["status"],
        "profiles": {PROVIDERS[p]: grant["profiles"].get(p, []) for p in PROVIDERS},
    }) for label, grant in grants]
    sections = {
        "profiles": sorted(profiles, key=lambda item: (item[1]["provider"], item[1]["name"])),
        "mappings": sorted(mappings, key=lambda item: (item[1]["provider"], item[1]["profile"])),
        "grants": sorted(records, key=lambda item: (item[1]["githubId"], item[1]["login"])),
    }
    origins = {f"{section}[{index}]": origin for section, items in sections.items()
               for index, (origin, _) in enumerate(items)}
    catalog = {
        "schemaVersion": catalog_check.SCHEMA_VERSION,
        "kind": "workbenches-contributor-catalog",
        "registryCommit": commit,
        "vault": {field: vault[field] for field in catalog_check.FIELDS["vault"] if field in vault},
        **{section: [item for _, item in items] for section, items in sections.items()},
    }
    return catalog, origins, unmarked


def output_directory(path: pathlib.Path) -> pathlib.Path:
    try:
        resolved = path.resolve(strict=True)
    except (OSError, RuntimeError):
        raise ExportError(["--output: the catalog directory does not exist"]) from None
    if not resolved.is_dir():
        raise ExportError(["--output: not a directory"])
    if any(os.path.lexists(folder / "scripts" / "compose-ai-profiles.py") for folder in (resolved, *resolved.parents)):
        raise ExportError(["--output: inside an openBenches checkout, which is public; "
                           "use a checkout of the private catalog repository"])
    return resolved


def write_catalog(directory: pathlib.Path, data: bytes) -> None:
    descriptor, temporary = tempfile.mkstemp(prefix=f".{catalog_check.CATALOG_FILE}.", suffix=".tmp", dir=directory)
    try:
        with os.fdopen(descriptor, "wb") as stream:
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(temporary, 0o600)
        os.replace(temporary, directory / catalog_check.CATALOG_FILE)
    finally:
        if os.path.lexists(temporary):
            os.unlink(temporary)


def plural(count: int, word: str) -> str:
    return f"{count} {word}" + ("" if count == 1 else "s")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Export a contributor catalog from a reviewed tenant registry commit.")
    parser.add_argument("--registry", required=True, type=pathlib.Path, help="checkout of the tenant registry")
    parser.add_argument("--commit", required=True, help="full ID of a commit on the approved branch")
    parser.add_argument("--output", required=True, type=pathlib.Path, help="checkout of the private catalog repository")
    parser.add_argument("--approved-ref", default="origin/main", help="approved branch of the registry (default: origin/main)")
    args = parser.parse_args(argv)
    if not catalog_check.COMMIT.fullmatch(args.commit):
        parser.error("--commit must be a full commit ID in lowercase hex")
    if not args.approved_ref or args.approved_ref.startswith("-"):
        parser.error("--approved-ref must name a branch")
    try:
        directory = output_directory(args.output)
        catalog, origins, unmarked = export(args.registry, args.commit, args.approved_ref)
        data = (json.dumps(catalog, indent=2) + "\n").encode("utf-8")
        files = catalog_check.read_directory(directory)
        files[catalog_check.CATALOG_FILE] = data
        try:
            catalog_check.check_catalog(files)
        except catalog_check.CatalogError as error:
            # The catalog was not written, so point each catalog place back at the registry.
            raise ExportError([f"{problem} (from {origins[match.group()]})"
                               if (match := PLACE.match(problem)) and match.group() in origins else problem
                               for problem in error.problems]) from None
        write_catalog(directory, data)
    except (ExportError, catalog_check.CatalogError) as error:
        print("Contributor catalog was not exported:", *(f"- {problem}" for problem in error.problems),
              sep="\n", file=sys.stderr)
        return 1
    except OSError:
        print("Contributor catalog was not exported: catalog.json could not be written", file=sys.stderr)
        return 1
    active = sum(grant["status"] == "active" for grant in catalog["grants"])
    print(f"Exported {catalog_check.CATALOG_FILE} from registry commit {args.commit[:12]}: "
          f"{plural(len(catalog['profiles']), 'profile')}, {plural(len(catalog['mappings']), 'mapping')}, "
          f"{plural(len(catalog['grants']), 'grant')} ({active} active); "
          f"{plural(unmarked, 'unmarked grant')} left out")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
