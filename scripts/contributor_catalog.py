#!/usr/bin/env python3
"""Check a contributor catalog repository against docs/contributor-catalog.md."""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import re
import stat
import sys
from typing import Any, Mapping


CATALOG_FILE = "catalog.json"
SCHEMA_VERSION = 1
PROVIDERS = {"claude", "codex"}
# Each allowed file: (required, size limit in bytes).
FILES = {
    CATALOG_FILE: (True, 1024 * 1024),
    "README.md": (False, 64 * 1024),
    ".github/CODEOWNERS": (False, 64 * 1024),
    ".github/workflows/catalog-check.yml": (False, 64 * 1024),
}
FOLDERS = {str(folder) for name in FILES for folder in pathlib.PurePosixPath(name).parents} - {"."}

NAME = re.compile(r"[a-z0-9][a-z0-9-]{0,62}")
UUID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
# Enterprise-managed logins contain "_"; some old ones end in "-" or contain "--".
LOGIN = re.compile(r"[A-Za-z0-9][A-Za-z0-9_-]{0,38}")
COMMIT = re.compile(r"[0-9a-f]{40}|[0-9a-f]{64}")
VAULT_NAME = re.compile(r"(?!.*--)[a-z][a-z0-9-]{1,22}[a-z0-9]")
CREDENTIAL_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,127}")
PROFILE_PATH = re.compile(r"[a-z0-9][a-z0-9._-]{0,62}(?:/[a-z0-9][a-z0-9._-]{0,62}){0,7}")
SECRET_NAME = re.compile(r"ai-credential-(?:claude|codex)-[a-z0-9][a-z0-9-]{0,62}")
IDENTIFIER = re.compile(r"[A-Za-z_][A-Za-z0-9_]{0,39}")
FILE_PART = re.compile(r"\.?[A-Za-z0-9_][A-Za-z0-9_.-]{0,39}")

TOKEN_FIELDS = ("accessToken", "refreshToken", "access_token", "refresh_token", "id_token")
# The lookbehind keeps the search linear on long runs of address characters.
EMAIL = re.compile(r"(?<![A-Za-z0-9._%+-])[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}")
CREDENTIAL = re.compile("|".join((
    r"(?<![A-Za-z0-9_-])sk-[A-Za-z0-9_-]{20,}",       # Claude and OpenAI keys
    r"eyJ[A-Za-z0-9_+/-]{16,}",                        # JWTs and other encoded JSON
    r"(?:gh[pousr]_|github_pat_)[A-Za-z0-9_]{20,}",    # GitHub tokens
    r"-----BEGIN [A-Z0-9 ]+-----",                     # PEM blocks
    r"ENC\[",                                          # SOPS-encrypted values
    r'"(?:%s)"[ \t]*:[ \t]*"[^"]' % "|".join(TOKEN_FIELDS),  # token fields with a value
)))
LEAKS = ((EMAIL, "contains an email address"), (CREDENTIAL, "contains something that looks like a credential"))


class CatalogError(ValueError):
    """The catalog failed the check; .problems lists every problem found."""

    def __init__(self, problems: list[str]):
        super().__init__("\n".join(problems))
        self.problems = list(problems)


class UnsupportedCatalogVersion(CatalogError):
    """The catalog uses a schema version this openBenches does not know."""


def _names(value: Any) -> bool:
    return isinstance(value, list) and all(isinstance(item, str) and NAME.fullmatch(item) for item in value)


LOWER = "lowercase letters, digits and hyphens"
# Section -> field -> (required, rule, what a valid value is). A rule is a pattern,
# a set of allowed strings, a type or a function. A test compares the field names
# and the required column with docs/contributor-catalog.md. type(...) is int keeps
# out True and 1.0.
FIELDS: dict[str, dict[str, tuple[bool, Any, str]]] = {
    "catalog": {
        "schemaVersion": (True, lambda value: type(value) is int and value == SCHEMA_VERSION, "1"),
        "kind": (True, {"workbenches-contributor-catalog"}, "workbenches-contributor-catalog"),
        "registryCommit": (True, COMMIT, "a full commit ID in lowercase hex"),
        "vault": (True, dict, "an object"),
        "profiles": (True, list, "a list"),
        "mappings": (True, list, "a list"),
        "grants": (True, list, "a list"),
    },
    "vault": {
        "tenantId": (True, UUID, "a lowercase UUID"),
        "subscriptionId": (True, UUID, "a lowercase UUID"),
        "vaultName": (True, VAULT_NAME, f"a Key Vault name of 3 to 24 {LOWER}"),
        "company": (True, NAME, LOWER),
    },
    "profiles": {
        "provider": (True, PROVIDERS, "claude or codex"),
        "name": (True, NAME, LOWER),
        "family": (True, NAME, LOWER),
        "aliases": (True, _names, "a list of names in the same form as name"),
        "status": (True, {"active", "planned", "disabled", "retired"}, "active, planned, disabled or retired"),
        "credentialId": (True, CREDENTIAL_ID, "letters, digits, dots, underscores and hyphens"),
        "credentialType": (True, {"subscription", "service-key"}, "subscription or service-key"),
        "profilePath": (False, PROFILE_PATH, "a relative folder of lowercase names"),
        "shareable": (False, bool, "true or false"),
    },
    "mappings": {
        "provider": (True, PROVIDERS, "claude or codex"),
        "profile": (True, NAME, "a profile name"),
        "secretName": (True, SECRET_NAME, "ai-credential-<provider>-<profile>"),
        "enabled": (True, bool, "true or false"),
    },
    "grants": {
        "githubId": (True, lambda value: type(value) is int and value > 0, "a numeric GitHub user ID"),
        "login": (True, LOGIN, "a GitHub login"),
        "status": (True, {"active", "ended"}, "active or ended"),
        "profiles": (True, dict, "an object with claude, codex or both"),
    },
}


def _valid(rule: Any, value: Any) -> bool:
    if isinstance(rule, re.Pattern):
        return isinstance(value, str) and rule.fullmatch(value) is not None
    if isinstance(rule, set):
        return isinstance(value, str) and value in rule
    return isinstance(value, rule) if isinstance(rule, type) else rule(value)


def _leaks(text: str) -> list[str]:
    return [message for pattern, message in LEAKS if pattern.search(text)]


def _label(name: object, pattern: re.Pattern = IDENTIFIER) -> str:
    """Show a name taken from the input only when it is plainly not a value."""
    plain = isinstance(name, str) and pattern.fullmatch(name) and not _leaks(name)
    return name if plain else "(name not shown)"


def _path_label(path: object) -> str:
    parts = path.split("/") if isinstance(path, str) else [None]
    return "/".join(_label(part, FILE_PART) for part in parts)


def _child(place: str, key: object) -> str:
    if isinstance(key, int):
        return f"{place}[{key}]"
    return f"{place}.{_label(key)}" if place else _label(key)


def _file_problem(name: object, size: int) -> str | None:
    """The allowed-file and size rules, shared by check_catalog and read_directory."""
    if name not in FILES:
        return f"{_path_label(name)}: this file is not allowed in a catalog repository"
    if size > FILES[name][1]:
        return f"{name}: larger than {FILES[name][1] // 1024} KiB"
    return None


def _decode(name: str, data: bytes, problems: list[str]) -> str | None:
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        text = None
    if text is None or text.startswith("\ufeff") or "\x00" in text:
        problems.append(f"{name}: must be UTF-8 text without a byte order mark")
        return None
    return text


def _load_json(text: str, problems: list[str]) -> dict[str, Any] | None:
    duplicates: list[str] = []

    def pairs(items: list[tuple[str, Any]]) -> dict[str, Any]:
        result: dict[str, Any] = {}
        for key, value in items:
            if key in result:
                duplicates.append(key)
            result[key] = value
        return result

    def constant(_text: str) -> Any:
        raise ValueError("NaN and Infinity are not allowed")

    def integer(digits: str) -> int:
        if len(digits) > 19:  # also keeps huge numbers from being slow to read
            raise ValueError("a number has too many digits")
        return int(digits)

    try:
        value = json.loads(text, object_pairs_hook=pairs, parse_constant=constant, parse_int=integer)
    except json.JSONDecodeError as error:
        # Keep only the text before any colon: the pure-Python decoder adds input there.
        problems.append(f"{CATALOG_FILE}: not valid JSON at line {error.lineno} column {error.colno}: "
                        f"{error.msg.split(':')[0]}")
        return None
    except RecursionError:
        problems.append(f"{CATALOG_FILE}: nested too deeply")
        return None
    except ValueError as error:
        problems.append(f"{CATALOG_FILE}: {error}")
        return None
    for key in dict.fromkeys(duplicates):
        problems.append(f"{CATALOG_FILE}: field {_label(key)} appears twice in one object")
    if not isinstance(value, dict):
        problems.append(f"{CATALOG_FILE}: must contain one JSON object")
        return None
    return value


def _scan_values(catalog: dict[str, Any], problems: list[str]) -> None:
    """Report email addresses and credentials anywhere in the catalog, keys included."""
    queue: list[tuple[Any, str]] = [(catalog, "")]
    for value, place in queue:  # grows as nested objects and lists are found
        for key, item in value.items() if isinstance(value, dict) else enumerate(value):
            text = item if isinstance(item, str) else ""
            if isinstance(key, str):
                # Key and value together, as a JSON token field would look in a text file.
                text = f'"{key}": "{text}"'
            problems.extend(f"{_child(place, key)}: {kind}" for kind in _leaks(text))
            if isinstance(item, (dict, list)):
                queue.append((item, _child(place, key)))


def _check_object(value: Any, section: str, place: str, problems: list[str]) -> bool:
    """Check one object against its table; return True when it is well formed."""
    where = place or CATALOG_FILE
    if not isinstance(value, dict):
        problems.append(f"{where}: must be an object")
        return False
    before = len(problems)
    table = FIELDS[section]
    problems.extend(f"{where}: unknown field {_label(name)}" for name in value if name not in table)
    for name, (required, rule, valid_value) in table.items():
        if name not in value:
            if required:
                problems.append(f"{where}: missing required field {name}")
        elif not _valid(rule, value[name]):
            problems.append(f"{_child(place, name)}: must be {valid_value}")
    if section == "grants" and isinstance(value.get("profiles"), dict):
        _check_chosen(value["profiles"], f"{place}.profiles", problems)
    if len(problems) > before:
        return False
    # Rules between fields of one object, once each field is valid on its own.
    if section == "profiles" and "shareable" in value and value["credentialType"] == "subscription":
        problems.append(f"{place}.shareable: not allowed for a subscription")
    if section == "mappings" and value["secretName"] != f"ai-credential-{value['provider']}-{value['profile']}":
        problems.append(f"{place}.secretName: must be ai-credential-<provider>-<profile>")
    return len(problems) == before


def _check_chosen(chosen: dict[str, Any], place: str, problems: list[str]) -> None:
    if not chosen:
        problems.append(f"{place}: must name claude, codex or both")
    for provider, names in chosen.items():
        where = _child(place, provider)
        if provider not in PROVIDERS:
            problems.append(f"{where}: only claude and codex are supported")
        elif not isinstance(names, list):
            problems.append(f"{where}: must be a list of full profile names")
        else:
            for index, name in enumerate(names):
                if isinstance(name, str) and any(mark in name for mark in "*?["):
                    problems.append(f"{where}[{index}]: wildcards are not allowed; list full profile names")
                elif not _valid(NAME, name):
                    problems.append(f"{where}[{index}]: must be a full profile name")
            if _names(names) and len(set(names)) < len(names):
                problems.append(f"{where}: names a profile twice")


def _section(catalog: dict[str, Any], section: str, key_field: str, problems: list[str]):
    """Return the well-formed items of one list, and the keys of the others.

    The keys are None when an item cannot be identified at all; then nothing that
    refers to this list is judged, so one fault gives no follow-on messages.
    """
    items = catalog.get(section)
    if not isinstance(items, list):
        return [], None
    good: list[tuple[str, dict[str, Any]]] = []
    doubtful: set[tuple[str, str]] | None = set()
    for index, item in enumerate(items):
        if _check_object(item, section, f"{section}[{index}]", problems):
            good.append((f"{section}[{index}]", item))
        elif doubtful is not None:
            if isinstance(item, dict) and _valid(PROVIDERS, item.get("provider")) and _valid(NAME, item.get(key_field)):
                doubtful.add((item["provider"], item[key_field]))
            else:
                doubtful = None
    return good, doubtful


def _once(seen: dict[tuple, str], key: tuple, place: str, message: str, problems: list[str]) -> None:
    if key in seen:
        problems.append(f"{place}: {message} {seen[key]}")
    seen.setdefault(key, place)


def _check_across(catalog: dict[str, Any], problems: list[str]) -> None:
    """The rules across the catalog, applied to well-formed parts only.

    A name may be a value pasted by mistake, so the messages give its place, never the name.
    """
    profiles, unsure_profiles = _section(catalog, "profiles", "name", problems)
    mappings, unsure_mappings = _section(catalog, "mappings", "profile", problems)
    grants, _ = _section(catalog, "grants", "", problems)
    known: dict[tuple[str, str], tuple[str, dict[str, Any]]] = {}
    seen: dict[tuple, str] = {}
    for place, profile in profiles:
        provider = profile["provider"]
        known.setdefault((provider, profile["name"]), (place, profile))
        _once(seen, ("credentialId", profile["credentialId"]), place, "credentialId is also used by", problems)
        names = [(f"{place}.name", profile["name"])]
        names += [(f"{place}.aliases[{index}]", alias) for index, alias in enumerate(profile["aliases"])]
        for where, name in names:
            _once(seen, ("name", provider, name), where, f"this {provider} name or alias is also used by", problems)
        folder = profile.get("profilePath", profile["name"])
        _once(seen, ("folder", provider, folder), place, f"this {provider} folder is also used by", problems)

    for place, mapping in mappings:
        key = (mapping["provider"], mapping["profile"])
        if key not in known and not (unsure_profiles is None or key in unsure_profiles):
            problems.append(f"{place}.profile: there is no {key[0]} profile with this name in this catalog")
        elif key in known and mapping["enabled"]:
            message = f"this {key[0]} profile already has an enabled mapping at"
            _once(seen, ("enabled", *key), place, message, problems)

    holders: dict[tuple[str, str], list[str]] = {}
    for place, grant in grants:
        _once(seen, ("githubId", grant["githubId"]), place, "githubId is also used by", problems)
        _once(seen, ("login", grant["login"].lower()), place, "login is also used by", problems)
        if grant["status"] != "active":
            continue
        chosen = [(provider, index, name) for provider, listed in grant["profiles"].items()
                  for index, name in enumerate(listed)]
        if not chosen:
            problems.append(f"{place}.profiles: an active grant must name at least one profile")
        for provider, index, name in chosen:
            where, key = f"{place}.profiles.{provider}[{index}]", (provider, name)
            if key not in known:
                if not (unsure_profiles is None or key in unsure_profiles):
                    problems.append(f"{where}: there is no {provider} profile with this name in this catalog")
                continue
            if known[key][1]["status"] != "active":
                problems.append(f"{where}: this profile is {known[key][1]['status']}, not active")
            if ("enabled", *key) not in seen and not (unsure_mappings is None or key in unsure_mappings):
                problems.append(f"{where}: this profile has no enabled mapping")
            holders.setdefault(key, []).append(place)

    for key, places in holders.items():
        place, profile = known[key]
        if len(places) > 1 and not profile.get("shareable"):
            kind = "a service key not marked shareable"
            if profile["credentialType"] == "subscription":
                kind = "a subscription"
            problems.append(f"{place}: {kind} may be in one active grant only, but {', '.join(places)} name it")


def check_catalog(files: Mapping[str, bytes]) -> dict[str, Any]:
    """Return the parsed catalog, or raise CatalogError listing every problem found.

    files maps repository-relative paths, with "/" separators, to their content.
    """
    problems: list[str] = []
    texts: dict[str, str] = {}
    for name in sorted(files, key=str):
        problem = _file_problem(name, len(files[name]))
        text = None if problem else _decode(name, files[name], problems)
        if problem:
            problems.append(problem)
        if text is not None:
            texts[name] = text
    catalog = None
    if CATALOG_FILE not in files:
        problems.append(f"{CATALOG_FILE}: this required file is missing")
    elif CATALOG_FILE in texts:
        catalog = _load_json(texts[CATALOG_FILE], problems)

    # Another schema version may allow other files and fields, so judge nothing else.
    version = catalog.get("schemaVersion") if catalog else None
    if type(version) is int and version != SCHEMA_VERSION:
        raise UnsupportedCatalogVersion([f"{CATALOG_FILE}: this catalog uses a schema version that this "
                                         "openBenches does not support; update openBenches and check again"])
    for name, text in texts.items():
        if name != CATALOG_FILE:
            for number, line in enumerate(text.split("\n"), 1):
                problems.extend(f"{name} line {number}: {kind}" for kind in _leaks(line))
    if catalog is not None:
        _scan_values(catalog, problems)
        _check_object(catalog, "catalog", "", problems)
        if isinstance(catalog.get("vault"), dict):
            _check_object(catalog["vault"], "vault", "vault", problems)
        _check_across(catalog, problems)
    if problems:
        raise CatalogError(problems)
    return catalog


def _read_file(path: pathlib.Path, limit: int) -> bytes:
    # O_NOFOLLOW: a file swapped for a link after lstat is still not followed.
    with open(os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0)), "rb") as stream:
        return stream.read(limit + 1)


def _read_tree(root: pathlib.Path) -> tuple[dict[str, bytes], list[str]]:
    if not os.path.isdir(root):
        raise CatalogError(["the catalog directory does not exist or is not a directory"])
    files: dict[str, bytes] = {}
    problems: list[str] = []
    folders = [""]
    for folder in folders:  # grows as allowed subfolders are found
        try:
            entries = sorted(os.listdir(root / folder))
        except OSError:
            problems.append(f"{_path_label(folder) if folder else 'the catalog directory'}: cannot be read")
            continue
        for name in (f"{folder}/{entry}" if folder else entry for entry in entries):
            try:
                info = os.lstat(root / name)
            except OSError:
                problems.append(f"{_path_label(name)}: cannot be read")
                continue
            mode = info.st_mode
            if name == ".git" and (stat.S_ISDIR(mode) or stat.S_ISREG(mode)):
                continue  # the repository's own Git data
            if stat.S_ISDIR(mode) and name in FOLDERS:
                folders.append(name)
            elif not stat.S_ISREG(mode):
                kind = "symbolic link" if stat.S_ISLNK(mode) else "folder" if stat.S_ISDIR(mode) else "special file"
                problems.append(f"{_path_label(name)}: this {kind} is not allowed in a catalog repository")
            elif problem := _file_problem(name, info.st_size):
                problems.append(problem)
            else:
                try:
                    data = _read_file(root / name, FILES[name][1])
                except OSError:
                    problems.append(f"{name}: cannot be read")
                    continue
                if problem := _file_problem(name, len(data)):  # it grew after lstat
                    problems.append(problem)
                else:
                    files[name] = data
    return files, problems


def read_directory(path: pathlib.Path) -> dict[str, bytes]:
    """Read a catalog checkout for check_catalog, or raise CatalogError listing every problem."""
    files, problems = _read_tree(pathlib.Path(path))
    if problems:
        raise CatalogError(problems)
    return files


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Check a contributor catalog repository.")
    parser.add_argument("directory", type=pathlib.Path, help="checkout of the catalog repository")
    args = parser.parse_args(argv)
    problems: list[str] = []
    catalog = None
    try:
        files, problems = _read_tree(args.directory)
        # A catalog.json that exists but was refused above already has its own message.
        if CATALOG_FILE in files or not os.path.lexists(args.directory / CATALOG_FILE):
            catalog = check_catalog(files)
    except UnsupportedCatalogVersion as error:
        problems = error.problems  # that version may allow other files
    except CatalogError as error:
        problems = problems + error.problems
    if problems or catalog is None:
        print("Contributor catalog is not valid:", *(f"- {problem}" for problem in problems),
              sep="\n", file=sys.stderr)
        return 1
    active = sum(grant["status"] == "active" for grant in catalog["grants"])
    print(f"Contributor catalog is valid: {len(catalog['profiles'])} profiles, "
          f"{len(catalog['mappings'])} mappings, {len(catalog['grants'])} grants ({active} active)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
