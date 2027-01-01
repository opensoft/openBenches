#!/usr/bin/env python3
"""Tests for the contributor catalog export. All data here is synthetic."""

from __future__ import annotations

import contextlib
import importlib.util
import io
import itertools
import json
import os
import pathlib
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


ROOT = pathlib.Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts" / "export-contributor-catalog.py"
GUIDE = ROOT / "docs" / "contributor-catalog.md"
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "scripts"))  # the export imports contributor_catalog from there
SPEC = importlib.util.spec_from_file_location("export_contributor_catalog", SCRIPT)
assert SPEC and SPEC.loader
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)
CHECK = MODULE.catalog_check

# Registry data that must never leave the registry carries this marker.
MARKER = "QQMARKERQQ"
EMAIL = f"{MARKER.lower()}@example.com"
# Values that also fit the profile-name rule: the credential scan knows the first but not the second.
NAME_SHAPED = ["sk-" + "a" * 24, "fedcba9876543210" * 2]
VAULT_NAME = "kv-example-aiprof-p01"
OLD = b'{"previous": "catalog"}\n'
SOURCE, VAULT = "ai/source.json", "ai/vault/azure-key-vault.json"
G1, G2 = "ai/grants/users/example-contributor-1.json", "ai/grants/users/example-contributor-2.json"
ENDED, ADMIN = "ai/grants/users/example-former-contributor.json", "ai/grants/users/example-admin.json"
# Git in these tests never reads or writes the real configuration of whoever runs them.
GIT_CONFIG = {"GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1"}
IDENTITY = {"GIT_AUTHOR_NAME": "Example Admin", "GIT_AUTHOR_EMAIL": "admin@example.invalid",
            "GIT_COMMITTER_NAME": "Example Admin", "GIT_COMMITTER_EMAIL": "admin@example.invalid"}
DELETE = object()
# Numbered messages keep two commits of the same tree and parent from being one commit.
COMMITS = itertools.count(1)


class Link(str):
    """A symbolic link in the registry; the value is its target."""


def git(repository: pathlib.Path, *args: str, stdin: str | None = None) -> str:
    environment = {name: value for name, value in os.environ.items() if not name.startswith("GIT_")}
    environment.update(GIT_CONFIG, **IDENTITY)
    result = subprocess.run(["git", "-C", str(repository), *args], input=stdin, capture_output=True, text=True,
                            env=environment, timeout=60, check=True)
    return result.stdout.strip()


def profile(provider: str, name: str, family: str, kind: str, **extra: object) -> dict:
    runtime = "codex" if provider == "openai" else provider
    value = {
        "name": name, "email": EMAIL, "family": family, "aliases": [], "status": "active",
        "plan": MARKER, "workspace": MARKER, "accountId": f"{MARKER}.account",
        "credentialId": f"example.{provider}.{name}.credential",
        "authentication": {"type": kind, "credentialRef": f"azure-key-vault://{VAULT_NAME}/ai-credential-{runtime}-{name}",
                           "escrowStatus": "available", "accountId": f"{MARKER}.account"},
    }
    value.update(extra)
    return value


def entry(provider: str, name: str, runtime: str | None = None, **extra: object) -> dict:
    runtime = runtime or ("codex" if provider == "openai" else provider)
    value = {"provider": runtime, "registryProvider": provider, "profile": name,
             "credentialId": f"example.{provider}.{name}.credential", "secretName": f"ai-credential-{runtime}-{name}",
             "enabled": True, "lifecycle": "active", "note": MARKER}
    value.update(extra)
    return value


def grant(user: str, profiles: dict, github_id: int | None = None, status: str = "active") -> dict:
    value: dict = {"version": 1, "user": user, "profiles": profiles}
    if github_id is not None:
        value["catalog"] = {"githubId": github_id, "status": status}
    return value


def registry() -> dict[str, object]:
    """A synthetic tenant registry: repository path -> JSON value, bytes or Link."""
    shared = profile("claude", "shared-001", "shared", "api_key")
    shared["authentication"]["shareable"] = True
    return {
        SOURCE: {
            "version": 1, "kind": "workbenches-ai-profile-source", "owner": {"type": "tenant", "id": "example"},
            "credentialContractVersion": 1,
            "profiles": {
                "claude": [
                    profile("claude", "team-001", "team", "subscription_oauth", aliases=["team1"],
                            profilePath="example/team/team-001"),
                    shared,
                    profile("claude", "team-002", "team", "subscription_oauth"),
                    profile("claude", "admin-001", "admin", "subscription_oauth"),
                ],
                "openai": [
                    profile("openai", "team-001", "team", "workspace_access_token"),
                    profile("openai", "svc-001", "service", "service_account"),
                ],
                "gemini": [{"name": MARKER, "email": EMAIL}],
                "grok": [],
                "glm": [],
            },
        },
        VAULT: {
            "schemaVersion": 1, "kind": "example-ai-credential-vault", "notes": MARKER,
            "tenantId": "00000000-0000-0000-0000-000000000001",
            "subscriptionId": "11111111-1111-1111-1111-111111111111",
            "vaultName": VAULT_NAME, "company": "example",
            "entries": [
                entry("claude", "team-001"),
                entry("claude", "team-001", credentialId=f"{MARKER}.earlier", enabled=False, lifecycle="retired"),
                entry("claude", "shared-001"),
                entry("claude", "team-002"),
                entry("claude", "admin-001"),
                entry("openai", "team-001"),
                entry("openai", "svc-001"),
                entry("openai", "team-001", runtime="pi", credentialId=MARKER),  # another runtime's secret
            ],
        },
        G1: grant("example-contributor-1", {"claude": ["team-001", "shared-001"]}, 1000002),
        G2: grant("example-contributor-2", {"claude": ["shared-001"], "openai": ["team-001", "svc-001"],
                                            "gemini": []}, 1000003),
        ENDED: grant("example-former-contributor", {"claude": ["team-002"]}, 1000001, "ended"),
        ADMIN: grant("example-admin", {"claude": ["*"], "openai": ["*"], "gemini": ["*"]}),
        "ai/grants/users/README.md": b"Grant notes are not read.\n",
        "ai/secrets/claude/team-001.credentials.sops.yaml": f"token: {MARKER}\n".encode(),
    }


def changed(file: str, keys: list, value: object) -> dict[str, object]:
    files = registry()
    target = files[file]
    for key in keys[:-1]:
        target = target[key]
    if value is DELETE:
        del target[keys[-1]]
    else:
        target[keys[-1]] = value
    return files


def expected(commit: str) -> dict:
    return {
        "schemaVersion": 1,
        "kind": "workbenches-contributor-catalog",
        "registryCommit": commit,
        "vault": {"tenantId": "00000000-0000-0000-0000-000000000001",
                  "subscriptionId": "11111111-1111-1111-1111-111111111111",
                  "vaultName": VAULT_NAME, "company": "example"},
        "profiles": [
            {"provider": "claude", "name": "shared-001", "family": "shared", "aliases": [], "status": "active",
             "credentialId": "example.claude.shared-001.credential", "credentialType": "service-key",
             "shareable": True},
            {"provider": "claude", "name": "team-001", "family": "team", "aliases": ["team1"], "status": "active",
             "credentialId": "example.claude.team-001.credential", "credentialType": "subscription",
             "profilePath": "example/team/team-001"},
            {"provider": "codex", "name": "svc-001", "family": "service", "aliases": [], "status": "active",
             "credentialId": "example.openai.svc-001.credential", "credentialType": "service-key"},
            {"provider": "codex", "name": "team-001", "family": "team", "aliases": [], "status": "active",
             "credentialId": "example.openai.team-001.credential", "credentialType": "subscription"},
        ],
        "mappings": [
            {"provider": provider, "profile": name, "secretName": f"ai-credential-{provider}-{name}", "enabled": True}
            for provider, name in (("claude", "shared-001"), ("claude", "team-001"), ("codex", "svc-001"),
                                   ("codex", "team-001"))
        ],
        "grants": [
            {"githubId": 1000001, "login": "example-former-contributor", "status": "ended",
             "profiles": {"claude": ["team-002"], "codex": []}},
            {"githubId": 1000002, "login": "example-contributor-1", "status": "active",
             "profiles": {"claude": ["team-001", "shared-001"], "codex": []}},
            {"githubId": 1000003, "login": "example-contributor-2", "status": "active",
             "profiles": {"claude": ["shared-001"], "codex": ["team-001", "svc-001"]}},
        ],
    }


def expected_bytes(commit: str) -> bytes:
    return (json.dumps(expected(commit), indent=2) + "\n").encode()


def snapshot(directory: pathlib.Path) -> dict[str, bytes | None]:
    return {path.name: path.read_bytes() if path.is_file() else None for path in directory.iterdir()}


class ExportTestCase(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        temporary = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temporary.cleanup)
        cls.base = pathlib.Path(temporary.name)
        cls.registry = cls.base / "registry"
        cls.registry.mkdir()
        git(cls.registry, "init", "-q", "-b", "main")
        cls.first = cls.commit(registry())  # an older tip of the approved branch
        git(cls.registry, "checkout", "-q", "-b", "side")
        cls.side = cls.commit(changed(G1, ["profiles", "claude"], ["team-001"]), publish=False)
        git(cls.registry, "checkout", "-q", "main")
        git(cls.registry, "merge", "-q", "--no-ff", "-m", "Merge the side branch", "side")
        cls.merge = git(cls.registry, "rev-parse", "HEAD")
        git(cls.registry, "update-ref", "refs/remotes/origin/main", cls.merge)
        git(cls.registry, "checkout", "-q", "-b", "feature")
        cls.feature = cls.commit(registry(), publish=False)
        git(cls.registry, "checkout", "-q", "main")

    @classmethod
    def commit(cls, files: dict[str, object], publish: bool = True) -> str:
        """Commit a whole registry on the current branch; publish moves origin/main to it."""
        shutil.rmtree(cls.registry / "ai", ignore_errors=True)
        for name, content in files.items():
            path = cls.registry / name
            path.parent.mkdir(parents=True, exist_ok=True)
            if isinstance(content, Link):
                os.symlink(content, path)
            elif isinstance(content, bytes):
                path.write_bytes(content)
            else:
                path.write_text(json.dumps(content, indent=2) + "\n", encoding="utf-8")
        git(cls.registry, "add", "-A")
        git(cls.registry, "commit", "-q", "--allow-empty", "-m", f"Registry change {next(COMMITS)}")
        commit = git(cls.registry, "rev-parse", "HEAD")
        if publish:
            git(cls.registry, "update-ref", "refs/remotes/origin/main", commit)
        return commit

    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.output = self.make_output(pathlib.Path(temporary.name) / "catalog")

    @staticmethod
    def make_output(path: pathlib.Path) -> pathlib.Path:
        path.mkdir(parents=True)
        (path / ".git").mkdir()  # the catalog repository's own Git data
        (path / "catalog.json").write_bytes(OLD)
        (path / "README.md").write_bytes(b"# Catalog\n\nChanged only by the export.\n")
        return path

    def run_export(self, commit: str, *extra: str, output: pathlib.Path | None = None,
                   registry_path: pathlib.Path | None = None) -> tuple[int, str, str]:
        argv = ["--registry", str(registry_path or self.registry), "--commit", commit,
                "--output", str(output or self.output), *extra]
        stdout, stderr = io.StringIO(), io.StringIO()
        with mock.patch.dict(os.environ, GIT_CONFIG), contextlib.redirect_stdout(stdout), \
                contextlib.redirect_stderr(stderr):
            code = MODULE.main(argv)
        return code, stdout.getvalue(), stderr.getvalue()

    def assertExports(self, commit: str, *extra: str, output: pathlib.Path | None = None) -> bytes:
        code, stdout, stderr = self.run_export(commit, *extra, output=output)
        self.assertEqual((code, stderr), (0, ""))
        self.assertTrue(stdout.startswith(f"Exported catalog.json from registry commit {commit[:12]}: "), stdout)
        self.assertNotIn(MARKER.lower(), stdout.lower())
        return ((output or self.output) / "catalog.json").read_bytes()

    def assertStops(self, commit: str, fragment: str, *extra: str, output: pathlib.Path | None = None,
                    registry_path: pathlib.Path | None = None) -> str:
        """Run an export that must stop, and return its messages."""
        before = snapshot(self.output)
        code, stdout, stderr = self.run_export(commit, *extra, output=output, registry_path=registry_path)
        self.assertEqual((code, stdout), (1, ""), stderr)
        self.assertTrue(stderr.startswith("Contributor catalog was not exported:"), stderr)
        self.assertIn(fragment, stderr)
        self.assertNotIn(MARKER.lower(), stderr.lower())
        self.assertNotIn("@", stderr)
        self.assertEqual(snapshot(self.output), before)  # old catalog.json kept, no temporary file left
        return stderr

    def assertAllStop(self, cases: list[tuple[dict[str, object], str]]) -> None:
        for files, fragment in cases:
            with self.subTest(fragment=fragment):
                self.assertStops(self.commit(files), fragment)


class ExportTests(ExportTestCase):
    def test_exports_only_granted_profiles_their_mappings_and_marked_grants(self) -> None:
        code, stdout, stderr = self.run_export(self.first)
        self.assertEqual((code, stderr), (0, ""))
        self.assertEqual(stdout, f"Exported catalog.json from registry commit {self.first[:12]}: 4 profiles, "
                                 "4 mappings, 3 grants (2 active); 1 unmarked grant left out\n")
        data = (self.output / "catalog.json").read_bytes()
        self.assertEqual(json.loads(data), expected(self.first))
        self.assertEqual(sorted(path.name for path in self.output.iterdir()), [".git", "README.md", "catalog.json"])
        self.assertEqual(stat.S_IMODE((self.output / "catalog.json").stat().st_mode), 0o600)
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(CHECK.main([str(self.output)]), 0)

    def test_no_registry_only_data_reaches_the_catalog(self) -> None:
        text = self.assertExports(self.first).decode()
        self.assertNotIn(MARKER.lower(), text.lower())
        self.assertNotIn("@", text)
        for field in ("email", "plan", "workspace", "accountId", "authentication", "escrowStatus", "lifecycle"):
            self.assertNotIn(f'"{field}"', text)
        catalog = json.loads(text)
        names = {(item["provider"], item["name"]) for item in catalog["profiles"]}
        self.assertNotIn(("claude", "team-002"), names)  # only in an ended grant
        self.assertNotIn(("claude", "admin-001"), names)  # only in an unmarked grant

    def test_output_uses_one_fixed_order_and_format(self) -> None:
        data = self.assertExports(self.first)
        self.assertEqual(data, expected_bytes(self.first))
        self.assertTrue(data.startswith(b'{\n  "schemaVersion": 1,\n  "kind": ') and data.endswith(b"}\n"))
        catalog = json.loads(data)
        self.assertEqual(list(catalog), list(CHECK.FIELDS["catalog"]))
        for section in ("profiles", "mappings", "grants"):
            for item in catalog[section]:
                self.assertEqual(list(item), [field for field in CHECK.FIELDS[section] if field in item])

    def test_the_same_commit_gives_the_same_bytes(self) -> None:
        first = self.assertExports(self.first)
        self.assertEqual(self.assertExports(self.first), first)
        other = self.make_output(self.base / "second-catalog")
        self.addCleanup(shutil.rmtree, other)
        self.assertEqual(self.assertExports(self.first, output=other), first)

    def test_the_working_tree_and_the_index_are_ignored(self) -> None:
        commit = self.commit(registry())
        (self.registry / SOURCE).write_text("{broken", encoding="utf-8")
        (self.registry / G1).unlink()
        extra = self.registry / "ai/grants/users/example-new.json"
        extra.write_text(json.dumps(grant("example-new", {"claude": ["*"]}, 1000009)), encoding="utf-8")
        git(self.registry, "add", str(extra))
        self.assertEqual(self.assertExports(commit), expected_bytes(commit))

    def test_replacement_objects_are_not_used(self) -> None:
        blob = git(self.registry, "rev-parse", f"{self.first}:{SOURCE}")
        replaced = changed(SOURCE, ["profiles", "claude", 0, "family"], "replaced")[SOURCE]
        replacement = git(self.registry, "hash-object", "-w", "--stdin", stdin=json.dumps(replaced))
        git(self.registry, "replace", blob, replacement)
        try:
            self.assertIn("replaced", git(self.registry, "cat-file", "blob", f"{self.first}:{SOURCE}"))
            self.assertEqual(self.assertExports(self.first), expected_bytes(self.first))
        finally:
            git(self.registry, "replace", "-d", blob)

    def test_the_guide_example_grant_is_accepted(self) -> None:
        section = GUIDE.read_text(encoding="utf-8").split("## Mark a contributor", 1)[1]
        example = json.loads(re.search(r"```json\n(.*?)```", section, re.S).group(1))
        files = {name: content for name, content in registry().items() if name not in (G1, G2, ENDED)}
        files[f"ai/grants/users/{example['user']}.json"] = example
        commit = self.commit(files)
        code, stdout, stderr = self.run_export(commit)
        self.assertEqual((code, stderr), (0, ""))
        self.assertIn(": 2 profiles, 2 mappings, 1 grant (1 active); 1 unmarked grant left out", stdout)


class HistoryTests(ExportTestCase):
    def test_a_commit_only_on_a_merged_side_branch_is_refused(self) -> None:
        self.assertStops(self.side, "is not in the first-parent history of the approved branch; "
                                    "merge the registry change first, then fetch it")

    def test_an_older_tip_and_a_merge_are_accepted(self) -> None:
        self.assertEqual(self.assertExports(self.first), expected_bytes(self.first))
        self.assertExports(self.merge)

    def test_an_unmerged_branch_is_refused(self) -> None:
        self.assertStops(self.feature, "is not in the first-parent history")

    def test_a_commit_that_is_not_fetched_is_refused_until_it_is(self) -> None:
        commit = self.commit(registry(), publish=False)
        self.assertStops(commit, "is not in the first-parent history")
        git(self.registry, "update-ref", "refs/remotes/origin/main", commit)
        self.assertExports(commit)

    def test_an_unknown_commit_is_refused(self) -> None:
        self.assertStops("0123456789abcdef" * 2 + "01234567", "is not in the registry checkout; fetch the approved")
        tree = git(self.registry, "rev-parse", f"{self.first}^{{tree}}")
        self.assertStops(tree, "is not in the registry checkout")

    def test_another_approved_ref(self) -> None:
        self.assertExports(self.first, "--approved-ref", "main")
        self.assertStops(self.side, "is not in the first-parent history", "--approved-ref", "main")
        for ref in ("nosuch", "main~0", "main^2", self.first, "origin/main:ai"):
            with self.subTest(ref=ref):
                self.assertStops(self.first, "--approved-ref: no such branch", "--approved-ref", ref)

    def test_the_registry_must_be_the_top_of_a_checkout(self) -> None:
        self.assertStops(self.first, "--registry: not the top folder of a Git checkout",
                         registry_path=self.registry / "ai")
        plain = self.base / "not-a-repository"
        plain.mkdir(exist_ok=True)
        self.assertStops(self.first, "--registry: not the top folder", registry_path=plain)


class UsageTests(ExportTestCase):
    def test_wrong_usage_exits_with_2_and_writes_nothing(self) -> None:
        before = snapshot(self.output)
        good = ["--registry", str(self.registry), "--output", str(self.output)]
        for args in (
            ["--commit", self.first[:12]], ["--commit", self.first.upper()], ["--commit", self.first + "0"],
            ["--commit", f"{self.first} "], ["--commit", MARKER], [],
            ["--commit", self.first, "--approved-ref=-h"], ["--commit", self.first, "--approved-ref=--output=x"],
            ["--commit", self.first, "--approved-ref="], ["--commit", self.first, "--unknown"],
        ):
            with self.subTest(args=args), contextlib.redirect_stderr(io.StringIO()) as stderr:
                with self.assertRaises(SystemExit) as caught:
                    MODULE.main(good + args)
                self.assertEqual(caught.exception.code, 2)
                self.assertNotIn(MARKER, stderr.getvalue())
                self.assertNotIn(self.first.upper(), stderr.getvalue())
        self.assertEqual(snapshot(self.output), before)


class GrantTests(ExportTestCase):
    def test_a_marked_grant_needs_a_numeric_github_id_and_a_status(self) -> None:
        githubId = "example-contributor-1.json catalog.githubId: must be the numeric GitHub user ID"
        exactly = "example-contributor-1.json catalog: must be an object with exactly githubId and status"
        status = "example-contributor-1.json catalog.status: must be active or ended"
        self.assertAllStop(
            [(changed(G1, ["catalog", "githubId"], value), githubId)
             for value in (MARKER, "1000002", True, 0, -5, 1000002.0, None, [1000002])]
            + [(changed(G1, ["catalog"], value), exactly) for value in ([1000002, "active"], None, {}, MARKER)]
            + [(changed(G1, ["catalog", "githubId"], DELETE), exactly),
               (changed(G1, ["catalog", "login"], MARKER), exactly)]
            + [(changed(G1, ["catalog", "status"], value), status) for value in ("paused", MARKER, None)])

    def test_a_marked_grant_lists_full_profile_names(self) -> None:
        wildcard = "wildcards are not allowed; list full profile names"
        self.assertAllStop([
            (changed(G1, ["profiles", "claude"], ["team-*"]), f"example-contributor-1.json profiles.claude[0]: {wildcard}"),
            (changed(G1, ["profiles", "claude"], ["team-001", "team-00?"]), f"profiles.claude[1]: {wildcard}"),
            (changed(G2, ["profiles", "openai"], ["team-[01]"]), f"example-contributor-2.json profiles.openai[0]: {wildcard}"),
            (changed(G1, ["profiles", "claude"], [f"{MARKER.lower()}*"]), wildcard),
            (changed(ENDED, ["profiles", "claude"], ["*"]), f"example-former-contributor.json profiles.claude[0]: {wildcard}"),
            (changed(G1, ["profiles", "claude"], ["Team-001"]), "profiles.claude[0]: must be a full profile name"),
            (changed(G1, ["profiles", "claude"], [MARKER]), "profiles.claude[0]: must be a full profile name"),
            (changed(G1, ["profiles", "claude"], [EMAIL]), "profiles.claude[0]: must be a full profile name"),
            (changed(G1, ["profiles", "claude"], [7]), "profiles.claude[0]: must be a full profile name"),
            (changed(G1, ["profiles", "claude"], "team-001"), "profiles.claude: must be a list of full profile names"),
            (changed(G1, ["profiles"], ["team-001"]), "example-contributor-1.json profiles: must be an object"),
        ])

    def test_only_claude_and_openai_profiles_can_be_marked(self) -> None:
        self.assertAllStop([
            (changed(G1, ["profiles", "gemini"], ["team-001"]), "profiles.gemini: only claude and openai profiles"),
            (changed(ENDED, ["profiles", "grok"], ["team-001"]), "profiles.grok: only claude and openai profiles"),
            (changed(G1, ["profiles", "glm"], "team-001"), "profiles.glm: must be a list"),
            (changed(G1, ["profiles", "codex"], ["team-001"]), "profiles.codex: the registry calls Codex openai"),
            (changed(G1, ["profiles", "codex"], []), "profiles.codex: the registry calls Codex openai"),
            (changed(G1, ["profiles", "copilot"], []), "profiles.copilot: not a provider the registry knows"),
            (changed(G1, ["profiles", MARKER], ["team-001"]), "profiles.(name not shown): not a provider"),
        ])

    def test_every_grant_file_must_be_readable_because_it_might_be_marked(self) -> None:
        cases = [(G1, b"{not json", "example-contributor-1.json: not valid JSON at line 1 column 2"),
                 (ADMIN, b"{not json", "example-admin.json: not valid JSON"),
                 (ADMIN, b"\xff\xfe{}", "example-admin.json: not valid JSON"),
                 (ADMIN, b'{"version": NaN}', "example-admin.json: NaN and Infinity are not allowed"),
                 (ADMIN, b"[" * 100000 + b"]" * 100000, "example-admin.json: not valid JSON"),
                 (ADMIN, b"[]", "example-admin.json: must contain one JSON object"),
                 (ADMIN, b'{"version": 1, "user": "example-admin", "profiles": {}, "catalog": null, "catalog": 1}',
                  "example-admin.json: a field appears twice in one object")]
        self.assertAllStop([({**registry(), name: data}, fragment) for name, data, fragment in cases] + [
            (changed(G1, ["version"], 2), "example-contributor-1.json: version must be 1"),
            (changed(G1, ["version"], True), "example-contributor-1.json: version must be 1"),
            (changed(ADMIN, ["version"], "1"), "example-admin.json: version must be 1"),
            (changed(G1, ["user"], "example-contributor-9"), "example-contributor-1.json: user must be the file name"),
            (changed(ADMIN, ["user"], MARKER), "example-admin.json: user must be the file name without .json"),
        ])

    def test_a_json_entry_that_is_not_a_regular_file_stops_the_export(self) -> None:
        self.assertAllStop([
            ({**registry(), "ai/grants/users/example-link.json": Link("example-admin.json")},
             "ai/grants/users/example-link.json: not a regular file"),
            ({**registry(), "ai/grants/users/example-folder.json/grant.json": grant("x", {})},
             "ai/grants/users/example-folder.json: not a regular file"),
        ])

    def test_other_files_in_the_grants_folder_are_ignored(self) -> None:
        files = {**registry(), "ai/grants/users/notes.txt": MARKER.encode(),
                 "ai/grants/users/archive/example-old.json": b"{not json", "ai/grants/users/example.json.bak": b"x"}
        commit = self.commit(files)
        self.assertEqual(self.assertExports(commit), expected_bytes(commit))

    def test_no_marked_grant_stops_the_export(self) -> None:
        files = registry()
        for name in (G1, G2, ENDED):
            del files[name]["catalog"]
        self.assertStops(self.commit(files), "ai/grants/users: no grant has a catalog object")
        files = {name: content for name, content in registry().items() if not name.startswith("ai/grants/")}
        self.assertStops(self.commit(files), "ai/grants/users: not found in the commit")

    def test_empty_lists_are_ignored(self) -> None:
        files = changed(G1, ["profiles", "openai"], [])
        files[ENDED]["profiles"]["gemini"] = []
        commit = self.commit(files)
        self.assertEqual(self.assertExports(commit), expected_bytes(commit))

    def test_only_an_ended_grant_may_list_no_profiles_and_both_lists_are_always_written(self) -> None:
        for shape in ({"claude": []}, {"claude": [], "openai": []}, {"gemini": []}, {}):
            with self.subTest(shape=shape, status="ended"):
                commit = self.commit(changed(ENDED, ["profiles"], shape))
                wanted = expected(commit)
                wanted["grants"][0]["profiles"] = {"claude": [], "codex": []}
                self.assertEqual(json.loads(self.assertExports(commit)), wanted)
            with self.subTest(shape=shape, status="active"):
                self.assertStops(self.commit(changed(G1, ["profiles"], shape)),
                                 "grants[1].profiles: an active grant must name at least one profile "
                                 "(from ai/grants/users/example-contributor-1.json)")


class RegistryTests(ExportTestCase):
    def test_source_and_vault_files_must_be_readable(self) -> None:
        missing = {name: content for name, content in registry().items() if name != SOURCE}
        self.assertAllStop([
            (missing, "ai/source.json: not found in the commit"),
            ({name: content for name, content in registry().items() if name != VAULT},
             "ai/vault/azure-key-vault.json: not found in the commit"),
            ({**registry(), SOURCE: b"{"}, "ai/source.json: not valid JSON"),
            ({**registry(), VAULT: Link("../source.json")}, "ai/vault/azure-key-vault.json: not valid JSON"),
            (changed(SOURCE, ["version"], 2), "ai/source.json: must be version 1 of workbenches-ai-profile-source"),
            (changed(SOURCE, ["kind"], MARKER), "ai/source.json: must be version 1"),
            (changed(SOURCE, ["profiles"], []), "ai/source.json profiles: must be an object"),
            (changed(SOURCE, ["profiles", "openai"], {}), "ai/source.json profiles.openai: must be a list"),
            (changed(SOURCE, ["profiles", "claude", 3], MARKER), "ai/source.json profiles.claude[3]: must be an object with a name"),
            (changed(SOURCE, ["profiles", "claude", 3, "name"], "team-001"),
             "ai/source.json profiles.claude[3]: has the same name as ai/source.json profiles.claude[0]"),
            (changed(VAULT, ["schemaVersion"], 2), "ai/vault/azure-key-vault.json: schemaVersion must be 1"),
            (changed(VAULT, ["vaultName"], DELETE), "ai/vault/azure-key-vault.json vaultName: must be the Key Vault name"),
            (changed(VAULT, ["entries"], {}), "ai/vault/azure-key-vault.json entries: must be a list"),
            (changed(VAULT, ["entries", 4], MARKER), "ai/vault/azure-key-vault.json entries[4]: must be an object"),
        ])

    def test_a_granted_profile_must_be_in_the_registry(self) -> None:
        self.assertStops(self.commit(changed(SOURCE, ["profiles", "claude", 0, "name"], "team-009")),
                         "example-contributor-1.json profiles.claude[0]: there is no claude profile with this name "
                         "in ai/source.json")

    def test_credential_type_comes_from_the_registry_login_type(self) -> None:
        self.assertEqual(MODULE.CREDENTIAL_TYPES, {"subscription_oauth": "subscription",
                                                   "workspace_access_token": "subscription",
                                                   "api_key": "service-key", "service_account": "service-key"})
        message = "ai/source.json profiles.claude[0] authentication.type: must be one of subscription_oauth"
        self.assertAllStop([
            (changed(SOURCE, ["profiles", "claude", 0, "authentication", "type"], MARKER), message),
            (changed(SOURCE, ["profiles", "claude", 0, "authentication", "type"], ["api_key"]), message),
            (changed(SOURCE, ["profiles", "claude", 0, "authentication", "type"], DELETE), message),
            (changed(SOURCE, ["profiles", "claude", 0, "authentication"], DELETE),
             "ai/source.json profiles.claude[0] authentication: must be an object"),
        ])

    def test_shareable_is_copied_only_as_true_on_a_service_key(self) -> None:
        message = "authentication.shareable: may only be true, and only for a service key"
        self.assertAllStop([
            (changed(SOURCE, ["profiles", "claude", 0, "authentication", "shareable"], True),
             f"ai/source.json profiles.claude[0] {message}"),
            (changed(SOURCE, ["profiles", "claude", 1, "authentication", "shareable"], False),
             f"ai/source.json profiles.claude[1] {message}"),
            (changed(SOURCE, ["profiles", "claude", 1, "authentication", "shareable"], "true"), message),
            (changed(SOURCE, ["profiles", "openai", 1, "authentication", "shareable"], 1), message),
        ])

    def test_a_mapping_is_used_only_when_it_agrees_with_the_profile(self) -> None:
        entries = ["entries"]
        self.assertAllStop([
            (changed(VAULT, entries + [0, "enabled"], False),
             "ai/grants/users/example-contributor-1.json profiles.claude[0]: this profile has no enabled mapping "
             "in ai/vault/azure-key-vault.json"),
            (changed(VAULT, entries + [0, "enabled"], "true"),
             "example-contributor-1.json profiles.claude[0]: this profile has no enabled mapping"),
            (changed(VAULT, entries + [5], {}),
             "example-contributor-2.json profiles.openai[0]: this profile has no enabled mapping"),
            (changed(VAULT, entries + [0, "lifecycle"], "retired"),
             "ai/vault/azure-key-vault.json entries[0]: lifecycle must be active"),
            (changed(VAULT, entries + [5, "registryProvider"], "claude"), "entries[5]: registryProvider must be openai"),
            (changed(VAULT, entries + [0, "credentialId"], MARKER),
             "entries[0]: credentialId must equal the one at ai/source.json profiles.claude[0]"),
            (changed(SOURCE, ["profiles", "openai", 1, "credentialId"], MARKER),
             "entries[6]: credentialId must equal the one at ai/source.json profiles.openai[1]"),
            (changed(VAULT, entries + [0, "secretName"], "ai-credential-claude-team-009"),
             "entries[0]: secretName must be ai-credential-<provider>-<profile>"),
            (changed(SOURCE, ["profiles", "claude", 0, "authentication", "credentialRef"],
                     "ai/secrets/claude/team-001.credentials.sops.yaml"),
             "ai/source.json profiles.claude[0] authentication.credentialRef: must be "
             "azure-key-vault://<vaultName>/ai-credential-<provider>-<profile>"),
            (changed(SOURCE, ["profiles", "claude", 0, "authentication", "credentialRef"],
                     "azure-key-vault://kv-other-aiprof-p01/ai-credential-claude-team-001"),
             "profiles.claude[0] authentication.credentialRef: must be"),
            (changed(VAULT, ["vaultName"], "kv-other-aiprof-p01"), "authentication.credentialRef: must be"),
            (changed(VAULT, entries + [1, "enabled"], True),
             "ai/vault/azure-key-vault.json entries[1]: a second enabled mapping for the same claude profile; "
             "the first is at ai/vault/azure-key-vault.json entries[0]"),
        ])

    def test_no_message_repeats_a_name_even_one_that_fits_the_name_rule(self) -> None:
        def granted(value: str, source: bool = True, entries: int = 1) -> dict[str, object]:
            """The registry plus a claude profile named value, its vault entries and its grant in G1."""
            files = registry()
            if source:
                files[SOURCE]["profiles"]["claude"].append(profile("claude", value, "team", "subscription_oauth"))
            files[VAULT]["entries"] += [entry("claude", value) for _ in range(entries)]
            files[G1]["profiles"]["claude"].append(value)
            return files

        place = f"{G1} profiles.claude[2]"
        for value in NAME_SHAPED:
            misnamed, moved, aliased = granted(value), granted(value), registry()
            misnamed[VAULT]["entries"][8]["secretName"] = "ai-credential-claude-team-009"
            moved[SOURCE]["profiles"]["claude"][4]["authentication"]["credentialRef"] = \
                f"azure-key-vault://kv-other-aiprof-p01/ai-credential-claude-{value}"
            for index in (0, 1):
                aliased[SOURCE]["profiles"]["claude"][index]["aliases"] = [value]
            cases = [
                (granted(value, source=False, entries=0),
                 f"{place}: there is no claude profile with this name in {SOURCE}"),
                (granted(value, entries=0), f"{place}: this profile has no enabled mapping in {VAULT}"),
                (granted(value, entries=2),
                 f"{VAULT} entries[9]: a second enabled mapping for the same claude profile; "
                 f"the first is at {VAULT} entries[8]"),
                (misnamed, f"{VAULT} entries[8]: secretName must be ai-credential-<provider>-<profile>"),
                (moved, f"{SOURCE} profiles.claude[4] authentication.credentialRef: must be "
                        "azure-key-vault://<vaultName>/ai-credential-<provider>-<profile>"),
            ]
            if value == NAME_SHAPED[0]:  # the grant check already refuses a name that looks like a credential
                cases = [(files, f"{place}: must be a full profile name") for files, _ in cases]
            cases.append((aliased, "profiles[1].aliases[0]: this claude name or alias is also used by "
                                   f"profiles[0].aliases[0] (from {SOURCE} profiles.claude[0])"))
            for files, fragment in cases:
                with self.subTest(value=value[:3], fragment=fragment):
                    self.assertNotIn(value, self.assertStops(self.commit(files), fragment))


class CheckTests(ExportTestCase):
    def test_the_whole_result_must_pass_the_check_and_problems_point_at_the_registry(self) -> None:
        both = changed(SOURCE, ["profiles", "claude", 0, "credentialId"], EMAIL)
        both[VAULT]["entries"][0]["credentialId"] = EMAIL
        named = {**registry(), f"ai/grants/users/{EMAIL}.json": grant(EMAIL, {"claude": ["team-002"]}, 1000009, "ended")}
        self.assertAllStop([
            (changed(SOURCE, ["profiles", "claude", 0, "status"], "disabled"),
             "grants[1].profiles.claude[0]: this profile is disabled, not active "
             "(from ai/grants/users/example-contributor-1.json)"),
            (changed(SOURCE, ["profiles", "claude", 0, "family"], MARKER),
             "profiles[1].family: must be lowercase letters, digits and hyphens (from ai/source.json profiles.claude[0])"),
            (changed(SOURCE, ["profiles", "claude", 0, "aliases"], DELETE),
             "profiles[1]: missing required field aliases (from ai/source.json profiles.claude[0])"),
            (changed(SOURCE, ["profiles", "openai", 1, "profilePath"], "../escape"),
             "profiles[2].profilePath: must be a relative folder of lowercase names (from ai/source.json profiles.openai[1])"),
            (both, "profiles[1].credentialId: contains an email address (from ai/source.json profiles.claude[0])"),
            (changed(G2, ["catalog", "githubId"], 1000002),
             "grants[2]: githubId is also used by grants[1] (from ai/grants/users/example-contributor-2.json)"),
            (changed(G2, ["profiles", "claude"], ["team-001"]),
             "profiles[1]: a subscription may be in one active grant only, but grants[1], grants[2] name it "
             "(from ai/source.json profiles.claude[0])"),
            (changed(G1, ["profiles", "claude"], ["team-001", "team-001"]),
             "grants[1].profiles.claude: names a profile twice (from ai/grants/users/example-contributor-1.json)"),
            (changed(G1, ["profiles", "claude"], []),
             "grants[1].profiles: an active grant must name at least one profile "
             "(from ai/grants/users/example-contributor-1.json)"),
            (named, "(from ai/grants/users/(name not shown))"),
            (changed(VAULT, ["tenantId"], MARKER), "vault.tenantId: must be a lowercase UUID"),
            (changed(VAULT, ["company"], DELETE), "vault: missing required field company"),
        ])

    def test_the_other_files_of_the_catalog_repository_are_checked_too(self) -> None:
        (self.output / "README.md").write_text(f"Ask {EMAIL}\n", encoding="utf-8")
        self.assertStops(self.first, "README.md line 1: contains an email address")
        (self.output / "README.md").write_text("# Catalog\n", encoding="utf-8")
        (self.output / "notes.txt").write_text("x", encoding="utf-8")
        self.assertStops(self.first, "notes.txt: this file is not allowed in a catalog repository")


class OutputTests(ExportTestCase):
    def test_the_output_directory_must_exist(self) -> None:
        self.assertStops(self.first, "--output: the catalog directory does not exist", output=self.output / "missing")
        self.assertStops(self.first, "--output: not a directory", output=self.output / "README.md")

    def test_an_openbenches_checkout_is_refused_after_resolving_links(self) -> None:
        checkout = self.base / "example-openbenches"
        (checkout / "scripts").mkdir(parents=True, exist_ok=True)
        (checkout / "scripts" / "compose-ai-profiles.py").write_text("# synthetic\n", encoding="utf-8")
        inside = checkout / "private" / "catalog"
        if not inside.exists():
            self.make_output(inside)
        link = self.base / "catalog-link"
        if not link.is_symlink():
            os.symlink(inside, link)
        message = "--output: inside an openBenches checkout, which is public"
        for output in (checkout, inside, link):
            with self.subTest(output=output.name):
                self.assertStops(self.first, message, output=output)
                self.assertEqual((inside / "catalog.json").read_bytes(), OLD)
        self.assertFalse((ROOT / "catalog.json").exists())
        self.assertStops(self.first, message, output=ROOT)
        self.assertFalse((ROOT / "catalog.json").exists())

    def test_a_failed_write_leaves_the_old_catalog_and_no_temporary_file(self) -> None:
        for name in ("replace", "fsync"):
            with self.subTest(step=name), mock.patch.object(MODULE.os, name, side_effect=OSError("synthetic")):
                self.assertStops(self.first, "catalog.json could not be written")


class CommandTests(ExportTestCase):
    def run_command(self, *args: str, **environment: str) -> subprocess.CompletedProcess:
        variables = {name: value for name, value in os.environ.items() if not name.startswith("GIT_")}
        variables.update(GIT_CONFIG, PYTHONDONTWRITEBYTECODE="1", **environment)
        return subprocess.run([sys.executable, str(SCRIPT), *args], capture_output=True, text=True, env=variables,
                              timeout=60, check=False)

    def test_runs_as_a_command_and_ignores_inherited_git_variables(self) -> None:
        decoy = self.base / "decoy"
        if not decoy.exists():
            decoy.mkdir()
            git(decoy, "init", "-q", "-b", "main")
            git(decoy, "commit", "-q", "--allow-empty", "-m", "Decoy")
        result = self.run_command(
            "--registry", str(self.registry), "--commit", self.first, "--output", str(self.output),
            GIT_DIR=str(decoy / ".git"), GIT_WORK_TREE=str(decoy), GIT_INDEX_FILE=str(decoy / ".git" / "index"),
            GIT_OBJECT_DIRECTORY=str(decoy / ".git" / "objects"), GIT_NAMESPACE="decoy")
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        self.assertEqual((self.output / "catalog.json").read_bytes(), expected_bytes(self.first))

    def test_problems_and_wrong_usage_never_show_a_traceback(self) -> None:
        common = ["--registry", str(self.registry), "--output", str(self.output)]
        for args, code in ((["--commit", self.side], 1), (["--commit", "abc123"], 2), ([], 2)):
            with self.subTest(args=args):
                result = self.run_command(*common, *args)
                self.assertEqual((result.returncode, result.stdout), (code, ""))
                self.assertNotIn("Traceback", result.stderr)


if __name__ == "__main__":
    unittest.main()
