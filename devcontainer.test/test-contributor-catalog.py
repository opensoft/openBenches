#!/usr/bin/env python3
"""Tests for the contributor catalog check. All data here is synthetic."""

from __future__ import annotations

import contextlib
import copy
import importlib.util
import io
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import time
import types
import unittest
from unittest import mock


ROOT = pathlib.Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts" / "contributor_catalog.py"
GUIDE = ROOT / "docs" / "contributor-catalog.md"
sys.dont_write_bytecode = True
SPEC = importlib.util.spec_from_file_location("contributor_catalog", SCRIPT)
assert SPEC and SPEC.loader
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)

EXAMPLE = json.loads((ROOT / "config" / "contributor-catalog.example.json").read_text(encoding="utf-8"))
# Every rejected value carries this marker, and no message may ever contain it.
MARKER = "QQMARKERQQ"
BAD = f"{MARKER} value"  # the space fails every format rule
EMAIL = f"{MARKER.lower()}@example.com"
# Fake credentials are joined from pieces so that secret scanners stay quiet.
CREDENTIALS = [
    "sk-" + "ant-api03-" + "Ab1" * 10,
    "sk-" + "proj-" + "Cd2" * 10,
    "ey" + "JhbGciOiJIUzI1NiJ9." + "ey" + "JzdWIiOiIxIn0.c2ln",
    "gh" + "p_" + "Ef3" * 12,
    "github" + "_pat_" + "Gh4" * 10,
    "-----BEGIN " + "OPENSSH PRIVATE KEY-----",
    "EN" + "C[AES256_GCM,data:abcd,iv:efgh,type:str]",
    '{"access' + 'Token": "' + "Ij5" * 5 + '"}',
    '{"refresh' + '_token": "' + "Kl6" * 5 + '"}',
    '{"id' + '_token": "' + "Mn7" * 5 + '"}',
]
# Values that also fit the profile-name rule: the credential scan knows the first but not the second.
NAME_SHAPED = ["sk-" + "a" * 24, "fedcba9876543210" * 2]
OPTIONAL_FILES = ["README.md", ".github/CODEOWNERS", ".github/workflows/catalog-check.yml"]
WORKFLOW = (
    "name: Catalog check\n"
    "on: [pull_request]\n"
    "jobs:\n"
    "  check:\n"
    "    runs-on: ubuntu-latest\n"
    "    steps:\n"
    "      - uses: actions/checkout@" + "0123456789abcdef" * 2 + "01234567\n"
    "      - run: python3 openBenches/scripts/contributor_catalog.py .\n"
)


def encode(value: object) -> bytes:
    return json.dumps(value, indent=2).encode("utf-8")


def example() -> dict:
    return copy.deepcopy(EXAMPLE)


def target(catalog: dict, section: str) -> tuple[dict, str]:
    """Return the first object of a section and the place prefix of its fields."""
    if section == "catalog":
        return catalog, ""
    if section == "vault":
        return catalog["vault"], "vault."
    return catalog[section][0], f"{section}[0]."


class CatalogTestCase(unittest.TestCase):
    def check(self, catalog: dict | None = None, extra: dict | None = None, raw: bytes | None = None) -> list[str]:
        """Return the problems found in one catalog, and fail if it passes."""
        files = {"catalog.json": raw if raw is not None else encode(example() if catalog is None else catalog)}
        files.update(extra or {})
        with self.assertRaises(MODULE.CatalogError) as caught:
            MODULE.check_catalog(files)
        self.assertNotIsInstance(caught.exception, MODULE.UnsupportedCatalogVersion)
        self.assertRepeatsNothing(caught.exception.problems)
        return caught.exception.problems

    def assertRepeatsNothing(self, problems: list[str]) -> None:
        self.assertTrue(problems)
        for problem in problems:
            self.assertNotIn(MARKER.lower(), problem.lower())
            for credential in CREDENTIALS:
                self.assertNotIn(credential, problem)

    def assertFinds(self, fragment: str, problems: list[str]) -> None:
        self.assertTrue(any(fragment in problem for problem in problems), problems)


class ExampleTests(CatalogTestCase):
    def test_example_passes_and_the_check_returns_the_catalog(self) -> None:
        self.assertEqual(MODULE.check_catalog({"catalog.json": encode(EXAMPLE)}), EXAMPLE)

    def test_example_shows_the_documented_cases(self) -> None:
        profiles = {(p["provider"], p["name"]): p for p in EXAMPLE["profiles"]}
        self.assertEqual({provider for provider, _ in profiles}, {"claude", "codex"})
        self.assertEqual({grant["status"] for grant in EXAMPLE["grants"]}, {"active", "ended"})
        self.assertTrue(any("profilePath" in p for p in profiles.values()))
        self.assertTrue(any("profilePath" not in p for p in profiles.values()))
        active = [g for g in EXAMPLE["grants"] if g["status"] == "active"]
        shared = [key for key, p in profiles.items() if p["credentialType"] == "service-key" and p.get("shareable")]
        self.assertTrue(any(sum(name in g["profiles"].get(provider, []) for g in active) >= 2
                            for provider, name in shared))

    def test_input_is_not_modified(self) -> None:
        for catalog in (example(), dict(example(), kind=BAD)):
            files = {"catalog.json": encode(catalog), "README.md": b"# Catalog\n", "notes.txt": b"x"}
            snapshot = dict(files)
            with self.assertRaises(MODULE.CatalogError):
                MODULE.check_catalog(types.MappingProxyType(files))  # read-only view: any write fails
            self.assertEqual(files, snapshot)
        MODULE.check_catalog(types.MappingProxyType({"catalog.json": encode(EXAMPLE)}))
        self.assertEqual(EXAMPLE, json.loads((ROOT / "config" / "contributor-catalog.example.json").read_text()))


class FileTests(CatalogTestCase):
    def test_unlisted_files_are_rejected_and_named(self) -> None:
        for name in ("notes.txt", ".git/config", "docs/README.md", ".github/workflows/other.yml"):
            with self.subTest(name=name):
                self.assertFinds(f"{name}: this file is not allowed", self.check(extra={name: b"x"}))
        self.assertFinds("(name not shown)/catalog.json: this file", self.check(extra={"./catalog.json": b"x"}))

    def test_unsafe_file_names_are_not_shown(self) -> None:
        problems = self.check(extra={f"{EMAIL}.txt": b"x", CREDENTIALS[3]: b"x", f"docs/{BAD}.md": b"x"})
        self.assertEqual(sum("(name not shown): this file is not allowed" in p for p in problems), 3, problems)
        self.assertFinds("docs/(name not shown)", problems)

    def test_missing_catalog_is_reported(self) -> None:
        with self.assertRaises(MODULE.CatalogError) as caught:
            MODULE.check_catalog({"README.md": b"# Catalog\n"})
        self.assertEqual(caught.exception.problems, ["catalog.json: this required file is missing"])

    def test_size_limits(self) -> None:
        self.assertFinds("catalog.json: larger than 1024 KiB", self.check(raw=encode(EXAMPLE) + b" " * (1 << 20)))
        self.assertFinds("README.md: larger than 64 KiB", self.check(extra={"README.md": b"a" * (64 * 1024 + 1)}))
        MODULE.check_catalog({"catalog.json": encode(EXAMPLE), "README.md": b"a\n" * (32 * 1024)})

    def test_optional_files_accept_ordinary_content(self) -> None:
        MODULE.check_catalog({
            "catalog.json": encode(EXAMPLE),
            "README.md": b"# Catalog\n\nChanged only by the export. See the openBenches guide.\n",
            ".github/CODEOWNERS": b"* @example-org/admins\n",
            ".github/workflows/catalog-check.yml": WORKFLOW.encode(),
        })

    def test_optional_files_reject_email_and_credentials(self) -> None:
        for name in OPTIONAL_FILES:
            for value in [EMAIL, *CREDENTIALS]:
                with self.subTest(name=name, value=value[:6]):
                    problems = self.check(extra={name: f"first line\nsee {value} here\n".encode()})
                    kind = "an email address" if value == EMAIL else "something that looks like a credential"
                    self.assertFinds(f"{name} line 2: contains {kind}", problems)

    def test_optional_files_must_be_utf8_text(self) -> None:
        for data in (b"caf\xe9\n", b"\xef\xbb\xbf# Catalog\n", b"binary\x00data"):
            with self.subTest(data=data):
                self.assertFinds("README.md: must be UTF-8 text", self.check(extra={"README.md": data}))


class JsonTests(CatalogTestCase):
    def test_duplicate_keys_are_rejected(self) -> None:
        text = encode(EXAMPLE).decode()
        text = text.replace('"kind": ', f'"kind": "{BAD}", "kind": ', 1)
        text = text.replace('"family": "team"', '"family": "team", "family": "team"', 1)
        problems = self.check(raw=text.encode())
        self.assertFinds("field kind appears twice in one object", problems)
        self.assertFinds("field family appears twice in one object", problems)

    def test_nan_and_infinity_are_rejected(self) -> None:
        for constant in ("NaN", "Infinity", "-Infinity"):
            with self.subTest(constant=constant):
                raw = encode(EXAMPLE).replace(b"1000001", constant.encode(), 1)
                self.assertEqual(self.check(raw=raw), ["catalog.json: NaN and Infinity are not allowed"])

    def test_invalid_utf8_and_byte_order_mark_are_rejected(self) -> None:
        for raw in (b"\xef\xbb\xbf" + encode(EXAMPLE), encode(EXAMPLE).replace(b"team", b"t\xffam", 1)):
            with self.subTest(raw=raw[:4]):
                self.assertFinds("catalog.json: must be UTF-8 text", self.check(raw=raw))

    def test_deep_nesting_is_a_problem_not_a_crash(self) -> None:
        self.assertEqual(self.check(raw=b"[" * 200000 + b"]" * 200000), ["catalog.json: nested too deeply"])
        catalog = example()
        catalog["deep"] = json.loads("[" * 400 + f'"{EMAIL}"' + "]" * 400)
        problems = self.check(catalog)
        self.assertFinds("catalog.json: unknown field deep", problems)
        self.assertFinds("contains an email address", problems)

    def test_invalid_json_gives_the_position_only(self) -> None:
        problems = self.check(raw=f'{{"kind": "{MARKER}\n'.encode())
        self.assertEqual(len(problems), 1)
        self.assertTrue(problems[0].startswith("catalog.json: not valid JSON at line 1"), problems)

    def test_top_level_must_be_one_object(self) -> None:
        for raw in (b"[]", b"null", b'"text"'):
            with self.subTest(raw=raw):
                self.assertEqual(self.check(raw=raw), ["catalog.json: must contain one JSON object"])

    def test_huge_numbers_are_rejected(self) -> None:
        raw = encode(EXAMPLE).replace(b"1000001", b"1" * 5000, 1)
        self.assertEqual(self.check(raw=raw), ["catalog.json: a number has too many digits"])


class VersionTests(CatalogTestCase):
    def test_unsupported_version_advises_an_update_and_judges_nothing_else(self) -> None:
        for version in (0, -1, 2, 10**6):
            with self.subTest(version=version):
                catalog = dict(example(), schemaVersion=version, extra=EMAIL, vault=BAD)
                files = {"catalog.json": encode(catalog), "notes.txt": b"x", "README.md": EMAIL.encode()}
                with self.assertRaises(MODULE.UnsupportedCatalogVersion) as caught:
                    MODULE.check_catalog(files)
                self.assertEqual(len(caught.exception.problems), 1)
                self.assertIn("update openBenches", caught.exception.problems[0])
                self.assertRepeatsNothing(caught.exception.problems)

    def test_a_version_that_is_not_an_integer_is_an_ordinary_problem(self) -> None:
        for version in (True, 1.0, "1", None, [1]):
            with self.subTest(version=version):
                self.assertEqual(self.check(dict(example(), schemaVersion=version)), ["schemaVersion: must be 1"])
        catalog = example()
        del catalog["schemaVersion"]
        self.assertEqual(self.check(catalog), ["catalog.json: missing required field schemaVersion"])


class FieldTests(CatalogTestCase):
    def test_every_field_rejects_a_bad_value_at_its_place_only(self) -> None:
        for section, fields in MODULE.FIELDS.items():
            for field in fields:
                with self.subTest(section=section, field=field):
                    catalog = example()
                    item, prefix = target(catalog, section)
                    item[field] = BAD
                    problems = self.check(catalog)
                    self.assertEqual(len(problems), 1, problems)
                    self.assertTrue(problems[0].startswith(f"{prefix}{field}: must be "), problems)

    def test_every_required_field_is_required(self) -> None:
        for section, fields in MODULE.FIELDS.items():
            for field in (name for name, spec in fields.items() if spec[0]):
                with self.subTest(section=section, field=field):
                    catalog = example()
                    item, prefix = target(catalog, section)
                    del item[field]
                    where = prefix.rstrip(".") or "catalog.json"
                    self.assertEqual(self.check(catalog), [f"{where}: missing required field {field}"])

    def test_optional_fields_may_be_left_out(self) -> None:
        catalog = example()
        del catalog["profiles"][0]["profilePath"]
        del catalog["profiles"][2]["shareable"]
        catalog["grants"][1]["profiles"]["claude"] = []
        MODULE.check_catalog({"catalog.json": encode(catalog)})

    def test_unknown_fields_are_named_only_when_plain(self) -> None:
        catalog = example()
        catalog["registryNote"] = "x"
        catalog["profiles"][0]["email"] = "x"
        problems = self.check(catalog)
        self.assertFinds("catalog.json: unknown field registryNote", problems)
        self.assertFinds("profiles[0]: unknown field email", problems)
        for name in (BAD, EMAIL, CREDENTIALS[3], "a" * 41, "registry-note"):
            with self.subTest(name=name[:12]):
                catalog = example()
                catalog["vault"][name] = "x"
                problems = self.check(catalog)
                self.assertFinds("vault: unknown field (name not shown)", problems)
                self.assertFalse(any(name in problem for problem in problems), problems)

    def test_values_must_match_in_full(self) -> None:
        for section, field, value in (
            ("profiles", "name", "team-001\n"), ("profiles", "name", " team-001"),
            ("catalog", "registryCommit", EXAMPLE["registryCommit"] + "\n"),
            ("vault", "tenantId", EXAMPLE["vault"]["tenantId"] + "\n"),
            ("grants", "login", "example-contributor-1\n"),
            ("mappings", "secretName", "ai-credential-claude-team-001\n"),
        ):
            with self.subTest(field=field, value=value):
                catalog = example()
                item, prefix = target(catalog, section)
                item[field] = value
                self.assertFinds(f"{prefix}{field}: must be", self.check(catalog))

    def test_patterns_accept_ascii_only(self) -> None:
        for section, field, value in (
            ("profiles", "name", "team-\u0660\u0660\u0661"), ("profiles", "family", "t\u0435am"),
            ("vault", "tenantId", EXAMPLE["vault"]["tenantId"][:-1] + "\uff11"),
            ("grants", "login", "exampl\u00e9"), ("profiles", "credentialId", "example.\u212aey"),
        ):
            with self.subTest(field=field):
                catalog = example()
                item, prefix = target(catalog, section)
                item[field] = value
                self.assertFinds(f"{prefix}{field}: must be", self.check(catalog))

    def test_ids_must_have_the_right_form(self) -> None:
        for value in (True, 1.0, "1000001", 0, -1, None):
            with self.subTest(githubId=value):
                catalog = example()
                catalog["grants"][0]["githubId"] = value
                self.assertEqual(self.check(catalog), ["grants[0].githubId: must be a numeric GitHub user ID"])
        for field, value in (("tenantId", "00000000-0000-0000-0000-00000000000A"), ("subscriptionId", "0" * 32)):
            with self.subTest(field=field):
                catalog = example()
                catalog["vault"][field] = value
                self.assertEqual(self.check(catalog), [f"vault.{field}: must be a lowercase UUID"])

    def test_github_logins_allow_underscores_and_old_forms(self) -> None:
        for login in ("name_company", "old-account-", "double--hyphen", "a", "A" * 39):
            with self.subTest(login=login):
                catalog = example()
                catalog["grants"][0]["login"] = login
                MODULE.check_catalog({"catalog.json": encode(catalog)})
        for login in ("_leading", "-leading", "a" * 40, "dot.ted", "two words", ""):
            with self.subTest(login=login):
                catalog = example()
                catalog["grants"][0]["login"] = login
                self.assertEqual(self.check(catalog), ["grants[0].login: must be a GitHub login"])

    def test_another_provider_is_rejected_where_it_appears(self) -> None:
        catalog = example()
        catalog["profiles"][0]["provider"] = "gemini"
        self.assertEqual(self.check(catalog), ["profiles[0].provider: must be claude or codex"])
        catalog = example()
        catalog["mappings"][0]["provider"] = "grok"
        self.assertEqual(self.check(catalog), ["mappings[0].provider: must be claude or codex"])
        catalog = example()
        catalog["grants"][0]["profiles"]["gemini"] = ["team-001"]
        self.assertEqual(self.check(catalog), ["grants[0].profiles.gemini: only claude and codex are supported"])

    def test_wildcards_are_rejected(self) -> None:
        for pattern in ("team-*", "team-00?", "team-[01]*", "*"):
            with self.subTest(pattern=pattern):
                catalog = example()
                catalog["grants"][0]["profiles"]["claude"] = [pattern]
                self.assertEqual(self.check(catalog), [
                    "grants[0].profiles.claude[0]: wildcards are not allowed; list full profile names"])

    def test_grant_profiles_are_full_names_listed_once(self) -> None:
        for chosen, message in (
            ({"claude": [BAD]}, "grants[0].profiles.claude[0]: must be a full profile name"),
            ({"claude": ["team-001", "team-001"]}, "grants[0].profiles.claude: names a profile twice"),
            ({"claude": "team-001"}, "grants[0].profiles.claude: must be a list of full profile names"),
            ({}, "grants[0].profiles: must name claude, codex or both"),
        ):
            with self.subTest(chosen=chosen):
                catalog = example()
                catalog["grants"][0]["profiles"] = chosen
                self.assertEqual(self.check(catalog), [message])

    def test_profile_path_is_a_plain_relative_folder(self) -> None:
        for value in ("/example/team", "../team", "example/../team", "example/", "example//team",
                      "example\\team", "Example/team", ".hidden/team", ""):
            with self.subTest(value=value):
                catalog = example()
                catalog["profiles"][0]["profilePath"] = value
                self.assertEqual(self.check(catalog), ["profiles[0].profilePath: must be a relative folder of lowercase names"])
        catalog = example()
        catalog["profiles"][0]["profilePath"] = "example/team-1/team_001.d"
        MODULE.check_catalog({"catalog.json": encode(catalog)})

    def test_shareable_is_not_allowed_for_a_subscription(self) -> None:
        for value in (True, False):
            with self.subTest(value=value):
                catalog = example()
                catalog["profiles"][0]["shareable"] = value
                self.assertEqual(self.check(catalog), ["profiles[0].shareable: not allowed for a subscription"])

    def test_secret_name_matches_provider_and_profile(self) -> None:
        for value in ("ai-credential-claude-shared-001", "ai-credential-codex-team-001"):
            with self.subTest(value=value):
                catalog = example()
                catalog["mappings"][0]["secretName"] = value
                self.assertEqual(self.check(catalog), [
                    "mappings[0].secretName: must be ai-credential-<provider>-<profile>"])

    def test_email_is_reported_where_it_appears(self) -> None:
        catalog = example()
        catalog["profiles"][0]["credentialId"] = EMAIL
        catalog["grants"][0]["login"] = EMAIL
        catalog["grants"][1]["note"] = f"ask {EMAIL}"
        problems = self.check(catalog)
        for place in ("profiles[0].credentialId", "grants[0].login", "grants[1].note"):
            self.assertIn(f"{place}: contains an email address", problems)

    def test_credentials_are_reported_where_they_appear(self) -> None:
        for value in CREDENTIALS:
            with self.subTest(value=value[:6]):
                catalog = example()
                catalog["profiles"][1]["aliases"] = [value]
                catalog["vault"]["company"] = value
                problems = self.check(catalog)
                self.assertIn("profiles[1].aliases[0]: contains something that looks like a credential", problems)
                self.assertIn("vault.company: contains something that looks like a credential", problems)
        catalog = example()
        catalog["profiles"][0]["access" + "Token"] = MARKER
        self.assertIn("profiles[0].accessToken: contains something that looks like a credential", self.check(catalog))

    def test_no_rejected_value_appears_in_any_message(self) -> None:
        catalog = {"schemaVersion": BAD, "kind": BAD, "registryCommit": EMAIL, BAD: EMAIL, "grants": [BAD]}
        catalog["vault"] = {field: BAD for field in MODULE.FIELDS["vault"]}
        catalog["profiles"] = [{field: BAD for field in MODULE.FIELDS["profiles"]}, {"aliases": [BAD, EMAIL]}]
        catalog["mappings"] = [{field: [BAD] for field in MODULE.FIELDS["mappings"]}, BAD]
        catalog["grants"] = [{"githubId": BAD, "login": EMAIL, "status": BAD, "profiles": {BAD: [BAD], "claude": [BAD]}}]
        files = {f"{BAD}.txt": b"x", f"docs/{EMAIL}": b"x", "README.md": f"{EMAIL}\n{CREDENTIALS[0]}".encode()}
        problems = self.check(catalog, extra=files)
        self.assertGreater(len(problems), 30)


class RuleTests(CatalogTestCase):
    def test_no_two_profiles_share_a_credential_id(self) -> None:
        catalog = example()
        catalog["profiles"][1]["credentialId"] = catalog["profiles"][0]["credentialId"]
        self.assertEqual(self.check(catalog), ["profiles[1]: credentialId is also used by profiles[0]"])

    def test_names_and_aliases_are_used_once_within_a_provider(self) -> None:
        for aliases, message in (
            (["team1"], "profiles[2].aliases[0]: this claude name or alias is also used by profiles[0].aliases[0]"),
            (["team-001"], "profiles[2].aliases[0]: this claude name or alias is also used by profiles[0].name"),
            (["shared-001"], "profiles[2].aliases[0]: this claude name or alias is also used by profiles[2].name"),
            (["extra", "extra"],
             "profiles[2].aliases[1]: this claude name or alias is also used by profiles[2].aliases[0]"),
        ):
            with self.subTest(aliases=aliases):
                catalog = example()
                catalog["profiles"][2]["aliases"] = aliases
                self.assertEqual(self.check(catalog), [message])
        catalog = example()
        catalog["profiles"][1]["aliases"] = ["team1"]  # another provider may reuse it
        MODULE.check_catalog({"catalog.json": encode(catalog)})

    def test_no_two_profiles_use_the_same_folder_within_a_provider(self) -> None:
        for index, path, message in (
            (2, "example/team/team-001", "profiles[2]: this claude folder is also used by profiles[0]"),
            (0, "shared-001", "profiles[2]: this claude folder is also used by profiles[0]"),
        ):
            with self.subTest(path=path):
                catalog = example()
                catalog["profiles"][index]["profilePath"] = path
                self.assertEqual(self.check(catalog), [message])
        catalog = example()
        catalog["profiles"][1]["profilePath"] = catalog["profiles"][0]["profilePath"]  # another provider
        MODULE.check_catalog({"catalog.json": encode(catalog)})

    def test_every_mapping_names_a_profile(self) -> None:
        catalog = example()
        catalog["mappings"].append({"provider": "codex", "profile": "shared-001",
                                    "secretName": "ai-credential-codex-shared-001", "enabled": False})
        self.assertEqual(self.check(catalog), [
            "mappings[3].profile: there is no codex profile with this name in this catalog"])

    def test_a_profile_has_at_most_one_enabled_mapping(self) -> None:
        catalog = example()
        catalog["mappings"].append(dict(catalog["mappings"][0]))
        self.assertEqual(self.check(catalog), [
            "mappings[3]: this claude profile already has an enabled mapping at mappings[0]"])
        catalog["mappings"][3]["enabled"] = False
        MODULE.check_catalog({"catalog.json": encode(catalog)})

    def test_an_active_grant_names_at_least_one_profile(self) -> None:
        catalog = example()
        catalog["grants"][0]["profiles"] = {"claude": [], "codex": []}
        self.assertEqual(self.check(catalog), ["grants[0].profiles: an active grant must name at least one profile"])
        catalog = example()
        catalog["grants"][2]["profiles"] = {"claude": []}
        MODULE.check_catalog({"catalog.json": encode(catalog)})

    def test_an_active_grant_names_profiles_in_the_catalog(self) -> None:
        for name in ("missing-001", "team1"):  # an alias is not a full profile name
            with self.subTest(name=name):
                catalog = example()
                catalog["grants"][0]["profiles"]["claude"][1] = name
                self.assertEqual(self.check(catalog), [
                    "grants[0].profiles.claude[1]: there is no claude profile with this name in this catalog"])

    def test_an_active_grant_names_active_profiles(self) -> None:
        for status in ("planned", "disabled", "retired"):
            with self.subTest(status=status):
                catalog = example()
                catalog["profiles"][1]["status"] = status
                self.assertEqual(self.check(catalog), [
                    f"grants[1].profiles.codex[0]: this profile is {status}, not active"])

    def test_an_active_grant_names_profiles_with_an_enabled_mapping(self) -> None:
        catalog = example()
        catalog["mappings"][1]["enabled"] = False
        self.assertEqual(self.check(catalog), ["grants[1].profiles.codex[0]: this profile has no enabled mapping"])
        del catalog["mappings"][1]
        self.assertEqual(self.check(catalog), ["grants[1].profiles.codex[0]: this profile has no enabled mapping"])

    def test_an_ended_grant_is_not_resolved(self) -> None:
        catalog = example()
        catalog["grants"][2]["profiles"] = {"claude": ["missing-001"], "codex": ["team-001"]}
        MODULE.check_catalog({"catalog.json": encode(catalog)})

    def test_a_github_id_or_login_appears_in_one_grant_only(self) -> None:
        catalog = example()
        catalog["grants"][2]["githubId"] = 1000001
        self.assertEqual(self.check(catalog), ["grants[2]: githubId is also used by grants[0]"])
        catalog = example()
        catalog["grants"][2]["login"] = "Example-Contributor-1"  # GitHub logins ignore case
        self.assertEqual(self.check(catalog), ["grants[2]: login is also used by grants[0]"])

    def test_a_subscription_belongs_to_one_active_grant(self) -> None:
        catalog = example()
        catalog["grants"][1]["profiles"]["claude"].append("team-001")
        self.assertEqual(self.check(catalog), [
            "profiles[0]: a subscription may be in one active grant only, but grants[0], grants[1] name it"])

    def test_a_service_key_is_shared_only_when_marked_shareable(self) -> None:
        for value in (False, None):
            with self.subTest(shareable=value):
                catalog = example()
                catalog["profiles"][2]["shareable"] = value
                if value is None:
                    del catalog["profiles"][2]["shareable"]
                self.assertEqual(self.check(catalog), [
                    "profiles[2]: a service key not marked shareable may be in one active grant only, "
                    "but grants[0], grants[1] name it"])

    def test_one_fault_gives_no_follow_on_messages(self) -> None:
        for change, message in (
            (lambda c: c["profiles"].__setitem__(0, BAD), "profiles[0]: must be an object"),
            (lambda c: c["mappings"].__setitem__(1, BAD), "mappings[1]: must be an object"),
            (lambda c: c["profiles"][0]["aliases"].append(BAD), "profiles[0].aliases: must be a list of names"),
            (lambda c: c["grants"][0].__setitem__("status", "paused"), "grants[0].status: must be active or ended"),
        ):
            with self.subTest(message=message):
                catalog = example()
                change(catalog)
                problems = self.check(catalog)
                self.assertEqual(len(problems), 1, problems)
                self.assertTrue(problems[0].startswith(message), problems)

    def test_every_problem_is_found_in_one_run(self) -> None:
        catalog = example()
        catalog["kind"] = BAD
        catalog["vault"]["tenantId"] = BAD
        catalog["registryNote"] = "x"
        catalog["grants"][0]["profiles"]["claude"] = ["team-*"]
        catalog["grants"][2]["githubId"] = 1000002
        problems = self.check(catalog, extra={"notes.txt": b"x", "README.md": EMAIL.encode()})
        for fragment in ("kind: must be", "vault.tenantId: must be", "unknown field registryNote", "wildcards",
                         "grants[2]: githubId is also used by grants[1]", "notes.txt: this file",
                         "README.md line 1: contains an email address"):
            self.assertFinds(fragment, problems)

    def test_no_message_repeats_a_name_even_one_that_fits_the_name_rule(self) -> None:
        def with_profile(value: str, status: str = "active", mappings: int = 0) -> dict:
            """The example plus a claude profile named value, at grants[0].profiles.claude[2]."""
            catalog = example()
            catalog["profiles"].append({"provider": "claude", "name": value, "family": "team", "aliases": [],
                                        "status": status, "credentialId": "example.claude.extra.credential",
                                        "credentialType": "subscription"})
            catalog["mappings"] += [{"provider": "claude", "profile": value, "enabled": True,
                                     "secretName": f"ai-credential-claude-{value}"} for _ in range(mappings)]
            catalog["grants"][0]["profiles"]["claude"].append(value)
            return catalog

        for value in NAME_SHAPED:
            granted, mapped, misnamed, aliased, folder = (example() for _ in range(5))
            granted["grants"][0]["profiles"]["claude"][1] = value
            mapped["mappings"].append({"provider": "claude", "profile": value,
                                       "secretName": f"ai-credential-claude-{value}", "enabled": False})
            misnamed["mappings"].append({"provider": "claude", "profile": value,
                                         "secretName": "ai-credential-claude-team-001", "enabled": False})
            for index in (0, 2):
                aliased["profiles"][index]["aliases"] = [value]
                folder["profiles"][index]["profilePath"] = value
            for catalog, message in (
                (granted, "grants[0].profiles.claude[1]: there is no claude profile with this name in this catalog"),
                (mapped, "mappings[3].profile: there is no claude profile with this name in this catalog"),
                (misnamed, "mappings[3].secretName: must be ai-credential-<provider>-<profile>"),
                (aliased, "profiles[2].aliases[0]: this claude name or alias is also used by profiles[0].aliases[0]"),
                (folder, "profiles[2]: this claude folder is also used by profiles[0]"),
                (with_profile(value), "grants[0].profiles.claude[2]: this profile has no enabled mapping"),
                (with_profile(value, "retired", 1),
                 "grants[0].profiles.claude[2]: this profile is retired, not active"),
                (with_profile(value, mappings=2),
                 "mappings[4]: this claude profile already has an enabled mapping at mappings[3]"),
            ):
                with self.subTest(value=value[:3], message=message):
                    problems = self.check(catalog)
                    self.assertIn(message, problems)
                    self.assertEqual([problem for problem in problems if value in problem], [])


class DirectoryTests(CatalogTestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = pathlib.Path(temporary.name) / "catalog"
        self.outside = pathlib.Path(temporary.name) / "outside"
        self.root.mkdir()
        self.outside.mkdir()
        self.write("catalog.json", encode(EXAMPLE))

    def write(self, name: str, data: bytes) -> pathlib.Path:
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return path

    def link(self, name: str, destination: pathlib.Path) -> None:
        try:
            os.symlink(destination, self.root / name)
        except (OSError, NotImplementedError):
            self.skipTest("symbolic links are not available")

    def read_problems(self) -> list[str]:
        with self.assertRaises(MODULE.CatalogError) as caught:
            MODULE.read_directory(self.root)
        self.assertRepeatsNothing(caught.exception.problems)
        return caught.exception.problems

    def test_reads_the_allowed_files_and_ignores_the_top_level_git_entry(self) -> None:
        self.write("README.md", b"# Catalog\n")
        self.write(".github/CODEOWNERS", b"* @example-org/admins\n")
        self.write(".github/workflows/catalog-check.yml", WORKFLOW.encode())
        self.write(".git/config", f"[user]\n\temail = {EMAIL}\n".encode())
        files = MODULE.read_directory(self.root)
        self.assertEqual(sorted(files), sorted(MODULE.FILES))
        MODULE.check_catalog(files)

    def test_a_git_file_is_ignored_only_at_the_top(self) -> None:
        self.write(".git", b"gitdir: ../elsewhere\n")
        self.assertEqual(sorted(MODULE.read_directory(self.root)), ["catalog.json"])
        self.write(".github/.git", b"gitdir: ../elsewhere\n")
        self.assertEqual(self.read_problems(), [".github/.git: this file is not allowed in a catalog repository"])

    def test_symbolic_links_are_rejected_without_being_followed(self) -> None:
        (self.outside / "catalog.json").write_text(EMAIL)
        (self.outside / "CODEOWNERS").write_text(EMAIL)
        (self.root / "catalog.json").unlink()
        self.link("catalog.json", self.outside / "catalog.json")
        self.link(".github", self.outside)
        with mock.patch.object(MODULE, "_read_file", wraps=MODULE._read_file) as reader:
            problems = self.read_problems()
        reader.assert_not_called()
        self.assertEqual(problems, [
            ".github: this symbolic link is not allowed in a catalog repository",
            "catalog.json: this symbolic link is not allowed in a catalog repository",
        ])

    @unittest.skipUnless(hasattr(os, "mkfifo"), "needs named pipes")
    def test_special_files_are_rejected_without_being_opened(self) -> None:
        os.mkfifo(self.root / "README.md")  # opening it would block
        self.assertEqual(self.read_problems(), ["README.md: this special file is not allowed in a catalog repository"])

    def test_a_file_over_its_limit_is_not_read(self) -> None:
        with open(self.root / "catalog.json", "r+b") as stream:
            stream.truncate(2 << 30)  # sparse, so the test stays small on disk
        with mock.patch.object(MODULE, "_read_file", wraps=MODULE._read_file) as reader:
            self.assertEqual(self.read_problems(), ["catalog.json: larger than 1024 KiB"])
        reader.assert_not_called()

    def test_unexpected_files_and_folders_are_reported(self) -> None:
        self.write("notes.txt", b"x")
        self.write("docs/guide.md", b"x")
        self.write(f"{BAD}.txt", b"x")
        self.write(EMAIL, b"x")
        self.write(".github/ISSUE_TEMPLATE/bug.md", b"x")
        self.assertCountEqual(self.read_problems(), [
            ".github/ISSUE_TEMPLATE: this folder is not allowed in a catalog repository",
            "(name not shown): this file is not allowed in a catalog repository",
            "docs: this folder is not allowed in a catalog repository",
            "notes.txt: this file is not allowed in a catalog repository",
            "(name not shown): this file is not allowed in a catalog repository",
        ])

    def test_a_missing_directory_is_a_problem(self) -> None:
        with self.assertRaises(MODULE.CatalogError) as caught:
            MODULE.read_directory(self.root / "missing")
        self.assertEqual(caught.exception.problems, ["the catalog directory does not exist or is not a directory"])


class CommandTests(DirectoryTests):
    def run_main(self, *args: str) -> tuple[int, str, str]:
        stdout, stderr = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            code = MODULE.main([str(arg) for arg in args] or [str(self.root)])
        return code, stdout.getvalue(), stderr.getvalue()

    def test_a_valid_catalog_prints_counts_only(self) -> None:
        self.assertEqual(self.run_main(), (0, "Contributor catalog is valid: 3 profiles, 3 mappings, 3 grants (2 active)\n", ""))

    def test_an_invalid_catalog_lists_every_problem_on_stderr(self) -> None:
        self.write("catalog.json", encode(dict(example(), kind=BAD)))
        self.write("notes.txt", b"x")
        code, stdout, stderr = self.run_main()
        self.assertEqual((code, stdout), (1, ""))
        self.assertEqual(stderr, "Contributor catalog is not valid:\n"
                                 "- notes.txt: this file is not allowed in a catalog repository\n"
                                 "- kind: must be workbenches-contributor-catalog\n")

    def test_a_refused_catalog_is_not_also_reported_missing(self) -> None:
        (self.outside / "catalog.json").write_bytes(encode(EXAMPLE))
        (self.root / "catalog.json").unlink()
        self.link("catalog.json", self.outside / "catalog.json")
        code, _stdout, stderr = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("catalog.json: this symbolic link is not allowed", stderr)
        self.assertNotIn("missing", stderr)

    def test_a_missing_catalog_is_reported_with_the_other_problems(self) -> None:
        (self.root / "catalog.json").unlink()
        self.write("notes.txt", b"x")
        code, _stdout, stderr = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("notes.txt: this file is not allowed", stderr)
        self.assertIn("catalog.json: this required file is missing", stderr)

    def test_a_missing_directory_is_reported_without_a_traceback(self) -> None:
        code, _stdout, stderr = self.run_main(self.root / "missing")
        self.assertEqual(code, 1)
        self.assertIn("the catalog directory does not exist", stderr)
        self.assertNotIn("Traceback", stderr)

    def test_an_unsupported_version_gives_only_the_advice(self) -> None:
        self.write("catalog.json", encode(dict(example(), schemaVersion=2, future="x")))
        self.write("future.json", b"{}")
        code, _stdout, stderr = self.run_main()
        self.assertEqual(code, 1)
        self.assertIn("update openBenches", stderr)
        self.assertNotIn("future", stderr)

    def test_wrong_usage_exits_with_2(self) -> None:
        for args in ([], ["one", "two"]):
            with self.subTest(args=args), contextlib.redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit) as caught:
                    MODULE.main(args)
                self.assertEqual(caught.exception.code, 2)

    def test_runs_as_a_command(self) -> None:
        environment = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
        result = subprocess.run([sys.executable, str(SCRIPT), str(self.root)], capture_output=True, text=True,
                                env=environment, timeout=60, check=False)
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        self.assertTrue(result.stdout.startswith("Contributor catalog is valid"))


def guide_tables() -> dict[str, dict[str, bool]]:
    """Return {heading: {name: required}} for each table in the guide with a Required column."""
    tables: dict[str, dict[str, bool]] = {}
    heading = ""
    for line in GUIDE.read_text(encoding="utf-8").splitlines():
        if line.startswith("#"):
            heading = line.lstrip("#").strip().strip("`")
        cells = [cell.strip() for cell in line.strip().strip("|").split("|")]
        if line.startswith("| `") and len(cells) >= 3 and cells[1] in ("Yes", "No"):
            tables.setdefault(heading, {})[cells[0].strip("`")] = cells[1] == "Yes"
    return tables


class GuideTests(unittest.TestCase):
    SECTIONS = {"Top level": "catalog", "vault": "vault", "profiles": "profiles", "mappings": "mappings",
                "grants": "grants"}
    FILE_TABLE = "Files in the catalog repository"

    def test_field_tables_match_the_code(self) -> None:
        tables = guide_tables()
        self.assertEqual(set(tables), set(self.SECTIONS) | {self.FILE_TABLE})
        documented = {self.SECTIONS[heading]: fields for heading, fields in tables.items() if heading in self.SECTIONS}
        coded = {section: {name: spec[0] for name, spec in fields.items()} for section, fields in MODULE.FIELDS.items()}
        self.assertEqual(documented, coded)

    def test_file_table_and_limits_match_the_code(self) -> None:
        self.assertEqual(guide_tables()[self.FILE_TABLE], {name: spec[0] for name, spec in MODULE.FILES.items()})
        text = GUIDE.read_text(encoding="utf-8")
        self.assertIn("UTF-8 text of at most 64 KiB", text)
        self.assertIn("`catalog.json` may be at most 1 MiB", text)
        limits = {name: spec[1] for name, spec in MODULE.FILES.items()}
        self.assertEqual(limits, {name: (1 << 20 if name == "catalog.json" else 64 << 10) for name in limits})


class SpeedTests(CatalogTestCase):
    def test_long_text_is_checked_quickly(self) -> None:
        start = time.monotonic()
        MODULE.check_catalog({"catalog.json": encode(EXAMPLE), "README.md": b"a." * 32000 + b"@"})
        catalog = example()
        catalog["note"] = "a" * 200_000 + "@"  # a quadratic search would take about a minute
        self.check(catalog)
        self.assertLess(time.monotonic() - start, 5)


if __name__ == "__main__":
    unittest.main()
