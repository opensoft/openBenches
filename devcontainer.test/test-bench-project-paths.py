#!/usr/bin/env python3
"""Check installed bench startup commands with Compose and a disposable home.

Initialize at least pyBench. The test also checks other installed project-only
benches, including the Ops example. No Docker daemon or bench image is needed.
"""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


def project_services():
    """Only standard project mounts need this alias. Whole-home mounts already work."""
    locations = ("*Benches/*Bench/.devcontainer/devcontainer.json",
                 "*Benches/*Bench/devcontainer.example/.devcontainer/devcontainer.json")
    for config in sorted(path for pattern in locations for path in ROOT.glob(pattern)):
        text = config.read_text()
        if "target=/workspace/projects," not in text:
            continue
        service = re.search(r'"service"\s*:\s*"([^"]+)"', text)
        if not service:
            raise ValueError(f"Missing service in {config}")
        name = service[1]
        if name == "cloud-bench":
            # Cloud maps the host home in addition to its workspace.
            continue
        compose = config.parent / "docker-compose.yml"
        if not compose.exists():
            compose = config.parent.parent / "docker-compose.yml"
        yield config, name, compose


def rendered_service(compose, name):
    # Compose v2 checks that env files exist even with --no-env-resolution.
    # Render only the tracked YAML with an empty environment in a temporary tree.
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        target = root / compose.relative_to(ROOT)
        target.parent.mkdir(parents=True)
        shutil.copyfile(compose, target)
        for parent in target.parents:
            (parent / ".env").touch()
            if parent == root:
                break
        model = subprocess.check_output(
            ["docker", "compose", "--env-file", os.devnull, "-f", str(target),
             "config", "--format", "json", "--no-env-resolution"],
            cwd=target.parent, timeout=25,
            env={"PATH": os.environ["PATH"], "USER": "bench-check", "HOME": temp,
                 "COMPOSE_PROJECT_NAME": "bench-path-test"},
        )
        return json.loads(model)["services"][name]


class ProjectWorktrees(unittest.TestCase):
    def check_service(self, config, name, compose):
        self.assertRegex(config.read_text(), r'"overrideCommand"\s*:\s*false')
        service = rendered_service(compose, name)
        self.assertTrue(service["init"])
        command = service["command"]
        self.assertEqual(command[:-1], ["/bin/bash", "-ec"])
        # Compose config doubles dollars for round-tripping. Redirect only the mount.
        script = command[-1].replace("$$", "$").replace("/workspace/projects", '"$MOUNT"')
        with tempfile.TemporaryDirectory() as temp:
            home = Path(temp)
            projects = home / "projects"
            mount = home / "mounted projects"
            # No real history ownership changes or long-running processes.
            for tool in ("id", "ln"):
                (home / tool).symlink_to(shutil.which(tool))
            (home / "sudo").symlink_to(shutil.which("true"))
            (home / "sleep").write_text('#!/bin/sh\ntest "$1" = infinity && echo ready\n')
            (home / "sleep").chmod(0o700)

            def start(conflict=False):
                run = subprocess.run(
                    [*command[:-1], script], cwd=home, timeout=5,
                    env={"HOME": temp, "PATH": temp, "MOUNT": str(mount)},
                    text=True, capture_output=True,
                )
                if conflict:
                    self.assertNotEqual(run.returncode, 0)
                    self.assertNotIn("ready", run.stdout)
                else:
                    self.assertEqual(run.returncode, 0, run.stderr)
                    self.assertEqual(run.stdout.strip(), "ready")

            start()
            self.assertFalse(os.path.lexists(projects))
            mount.mkdir()
            start()
            self.assertTrue(projects.is_symlink())
            self.assertTrue(projects.samefile(mount))
            inode = projects.lstat().st_ino
            start()
            self.assertEqual(projects.lstat().st_ino, inode)
            self.assertTrue(projects.samefile(mount))
            projects.unlink()
            projects.symlink_to("other")
            start(conflict=True)
            (home / "other").mkdir()
            start(conflict=True)
            self.assertEqual(os.readlink(projects), "other")
            projects.unlink()
            projects.write_text("preserve")
            start(conflict=True)
            self.assertEqual(projects.read_text(), "preserve")
            projects.unlink()
            projects.mkdir()
            start(conflict=True)
            self.assertEqual(list(projects.iterdir()), [])

    def test_installed_project_mounts(self):
        checked = set()
        for config, name, compose in project_services():
            with self.subTest(config=str(config.relative_to(ROOT))):
                self.check_service(config, name, compose)
                checked.add(name)
        self.assertIn("py-bench", checked, "Run with the pyBench submodule initialized")
        print("Checked project aliases:", ", ".join(sorted(checked)))


if __name__ == "__main__":
    unittest.main()
