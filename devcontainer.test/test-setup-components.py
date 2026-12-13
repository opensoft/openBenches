#!/usr/bin/env python3
"""Installation evidence and scoped removal using disposable fixtures."""
import importlib.util
import contextlib
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'scripts'))
spec = importlib.util.spec_from_file_location('components', ROOT / 'scripts/setup-components.py')
components = importlib.util.module_from_spec(spec)
spec.loader.exec_module(components)


class ToolRemovalTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(); self.addCleanup(self.temporary.cleanup)
        self.home = Path(self.temporary.name)
        self.addCleanup(patch.stopall)
        patch.object(components.Path, 'home', return_value=self.home).start()
        patch.object(components, 'package_installation', return_value=None).start()
        self.which = patch.object(components.shutil, 'which', return_value=None).start()

    def executable(self, path):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text('#!/bin/sh\nexit 0\n'); path.chmod(0o755)
        return path

    def test_saved_terminal_settings_are_not_installed_apps(self):
        for name in ('.warp', '.waveterm'):
            (self.home / name).mkdir()
        self.assertFalse(components.tool_installed('warp'))
        self.assertFalse(components.tool_installed('wave'))

    def test_native_binary_outside_path_is_detected(self):
        binary = self.executable(self.home / '.local/bin/claude')
        self.assertEqual(components.executable_paths('claude_cli'), [binary])

    def test_native_claude_removal_preserves_credentials_and_projects(self):
        version = self.executable(self.home / '.local/share/claude/versions/1.0')
        launcher = self.home / '.local/bin/claude'; launcher.parent.mkdir(parents=True)
        launcher.symlink_to(version)
        credential = self.home / '.claude/.credentials.json'; credential.parent.mkdir()
        credential.write_text('fixture credential')
        project = self.home / 'projects/local-work'; project.parent.mkdir()
        project.write_text('fixture project')
        components.uninstall_tool('claude_cli')
        self.assertFalse(launcher.exists())
        self.assertFalse(version.exists())
        self.assertEqual(credential.read_text(), 'fixture credential')
        self.assertEqual(project.read_text(), 'fixture project')

    def test_native_launcher_to_unrecognized_target_is_preserved(self):
        target = self.executable(self.home / 'personal/claude')
        launcher = self.home / '.local/bin/claude'; launcher.parent.mkdir(parents=True)
        launcher.symlink_to(target)
        with self.assertRaisesRegex(ValueError, 'Unrecognized installation'):
            components.uninstall_tool('claude_cli')
        self.assertTrue(launcher.is_symlink())
        self.assertTrue(target.is_file())

    def npm_fixture(self, component):
        prefix = self.home / 'actual-prefix'
        package = prefix / 'lib/node_modules' / components.NPM[component]
        package.mkdir(parents=True)
        (package / 'package.json').write_text(json.dumps({'name': components.NPM[component]}))
        target = self.executable(package / 'cli.js')
        launcher = prefix / 'bin' / components.COMMANDS[component][0]
        launcher.parent.mkdir(parents=True); launcher.symlink_to(target)
        return prefix, launcher

    def test_npm_removes_actual_prefix_instead_of_new_empty_prefix(self):
        prefix, launcher = self.npm_fixture('codex_cli')
        self.which.side_effect = lambda name: '/fixture/npm' if name == 'npm' else None
        with patch.object(components, 'read_command', return_value=subprocess.CompletedProcess([], 0, str(self.home / 'empty-prefix'))):
            command = components.npm_removal('codex_cli', launcher)
        self.assertEqual(command, ['/fixture/npm', 'uninstall', '--global', '--ignore-scripts', '--prefix', str(prefix), '@openai/codex'])

    def test_npm_does_not_remove_unrelated_binary(self):
        _, _ = self.npm_fixture('codex_cli')
        unrelated = self.executable(self.home / 'personal/codex')
        self.which.side_effect = lambda name: '/fixture/npm' if name == 'npm' else None
        with patch.object(components, 'read_command', return_value=subprocess.CompletedProcess([], 0, str(self.home / 'actual-prefix'))):
            self.assertIsNone(components.npm_removal('codex_cli', unrelated))
        self.assertTrue(unrelated.is_file())

    def test_npm_removal_is_verified_and_failed_removal_stays_installed(self):
        for succeeds in (False, True):
            with self.subTest(succeeds=succeeds):
                prefix, launcher = self.npm_fixture('pi_cli')
                self.which.side_effect = lambda name: str(launcher) if name == 'pi' and launcher.exists() else ('/fixture/npm' if name == 'npm' else None)
                def apply(_):
                    if succeeds: launcher.unlink()
                with patch.object(components, 'read_command', return_value=subprocess.CompletedProcess([], 0, str(prefix))), patch.object(components, 'apply_command', side_effect=apply):
                    if succeeds:
                        components.uninstall_tool('pi_cli')
                    else:
                        with self.assertRaisesRegex(ValueError, 'still installed'):
                            components.uninstall_tool('pi_cli')
                        self.assertTrue(launcher.exists())
                        launcher.unlink()
                # Keep this subtest's metadata out of the next fixture.
                import shutil
                shutil.rmtree(prefix)

    def test_native_agy_standalone_binary_is_removed(self):
        binary = self.executable(self.home / '.local/bin/agy')
        binary.write_bytes(b'\x7fELFfixture native binary')
        components.uninstall_tool('antigravity_cli')
        self.assertFalse(binary.exists())

    def test_custom_local_wrapper_is_preserved(self):
        binary = self.executable(self.home / '.local/bin/agy')
        with self.assertRaisesRegex(ValueError, 'Unrecognized installation'):
            components.uninstall_tool('antigravity_cli')
        self.assertTrue(binary.exists())

    def test_setup_removes_host_cli_after_required_docker_check_without_installing_node(self):
        repo = self.home / 'repo'; repo.mkdir()
        import shutil
        shutil.copytree(ROOT / 'scripts', repo / 'scripts', ignore=shutil.ignore_patterns('__pycache__'))
        shutil.copytree(ROOT / 'config', repo / 'config')
        shutil.copytree(ROOT / 'credential-container', repo / 'credential-container', ignore=shutil.ignore_patterns('__pycache__'))
        for name in ('setup.sh', 'bootstrap.sh'): shutil.copy(ROOT / name, repo / name)
        prefix = self.home / '.local'
        package = prefix / 'lib/node_modules/@openai/codex'; package.mkdir(parents=True)
        (package / 'package.json').write_text('{"name":"@openai/codex"}')
        target = self.executable(package / 'cli.js')
        launcher = prefix / 'bin/codex'; launcher.parent.mkdir(parents=True); launcher.symlink_to(target)
        binary = self.home / 'fake-bin'; binary.mkdir()
        # Expose only required utilities. Never let a fixture fall through to
        # the engineer's real CLI installations or package-manager executables.
        for name in ('bash', 'sh', 'python3', 'git', 'jq', 'curl', 'date', 'dirname',
                     'mkdir', 'tee', 'ls', 'tail', 'xargs', 'rm', 'mktemp', 'whoami',
                     'id', 'sleep', 'uname', 'tput', 'clear', 'cat', 'cmp', 'hostname', 'grep', 'head'):
            # shutil.which is patched for unit probes in this class; resolve
            # the utilities through the subprocess shell instead.
            located = subprocess.check_output(['/bin/sh', '-c', 'command -v "$1"', 'sh', name], text=True).strip()
            (binary / name).symlink_to(located)
        for name, body in {
            'docker': '#!/bin/bash\necho "docker $*" >> "$HOME/actions"\nif [[ "$1" == info ]]; then echo linux; exit 0; fi\nexit 99\n',
            'npm': '#!/bin/bash\nif [[ "$1" == prefix ]]; then echo "$HOME/empty-prefix"; elif [[ "$1" == uninstall ]]; then echo uninstall >> "$HOME/actions"; rm "$HOME/.local/bin/codex"; else echo "unexpected npm $*" >> "$HOME/actions"; exit 99; fi\n',
        }.items():
            path = binary / name; path.write_text(body); path.chmod(0o755)
        interactive = repo / 'scripts/interactive-setup.sh'
        interactive.rename(repo / 'scripts/interactive-real.sh')
        interactive.write_text('''#!/bin/bash
if [[ "$1" == --select-only ]]; then
    echo '{"schemaVersion":1,"components":[{"key":"codex_cli","action":"uninstall"}]}' > "$2"
else exec bash "$(dirname "$0")/interactive-real.sh" "$@"; fi
''')
        interactive.chmod(0o755)
        env = {key: value for key, value in os.environ.items() if not key.startswith(('WORKBENCHES_', 'OPENAI_', 'ANTHROPIC_', 'CODEX_', 'CLAUDE_'))}
        env.update(WORKBENCHES_TEST_NATIVE_TOOLS="1", HOME=str(self.home), XDG_CONFIG_HOME=str(self.home / '.config'),
                   XDG_DATA_HOME=str(self.home / '.local/share'), AGENT_PROTOCOL_ROOT=str(self.home / '.agents'),
                   PATH=str(binary) + ':' + str(prefix / 'bin'), TERM='xterm')
        result = subprocess.run(['bash', str(repo / 'setup.sh')], env=env,
                                stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse(launcher.exists())
        self.assertIn('Docker is available', result.stdout)
        actions = (self.home / 'actions').read_text().splitlines()
        self.assertIn('uninstall', actions)
        self.assertTrue(any('docker info' in action for action in actions), actions)
        self.assertFalse(any('unexpected npm' in action for action in actions), actions)


class SnapInventoryTests(unittest.TestCase):
    def test_unavailable_snap_daemon_is_probed_once_with_a_short_deadline(self):
        with tempfile.TemporaryDirectory() as temporary, \
                patch.object(components.Path, 'home', return_value=Path(temporary)), \
                patch.object(components, 'native_which', side_effect=lambda name: '/usr/bin/snap' if name == 'snap' else None), \
                patch.object(components, 'read_command', side_effect=subprocess.TimeoutExpired(['snap', 'list'], 2)) as read, \
                contextlib.redirect_stdout(io.StringIO()) as output:
            components.tool_statuses()
        read.assert_called_once_with(['snap', 'list'], timeout=2)
        self.assertIn('codex_cli\tnot installed', output.getvalue())
        self.assertEqual(len(output.getvalue().splitlines()), len(components.COMMANDS))

    def test_only_exact_installed_snap_names_are_removable(self):
        result = subprocess.CompletedProcess([], 0, 'Name Version Rev Tracking Publisher Notes\ncodex-bin 1 2 latest/stable test -\nunrelated 1 2 latest/stable test -\n')
        with patch.object(components, 'native_which', side_effect=lambda name: '/usr/bin/snap' if name == 'snap' else None), \
                patch.object(components, 'read_command', return_value=result):
            self.assertEqual(components.package_installation('codex_cli'), ['snap', 'remove', 'codex-bin'])
            self.assertIsNone(components.package_installation('claude_cli'))


class BenchRemovalTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(); self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        (self.root / 'config').mkdir()
        (self.root / 'config/bench-config.json').write_text(json.dumps({'benches': {'pyBench': {'path': 'devBenches/pyBench'}}}))
        self.checkout = self.root / 'devBenches/pyBench'; self.checkout.mkdir(parents=True)
        self.note = self.checkout / 'local-work'; self.note.write_text('keep local work')
        self.container = {'Id': 'selected', 'Name': '/py-bench', 'Config': {'Image': 'py-bench:latest', 'Labels': {'com.docker.compose.project.working_dir': str(self.checkout)}}, 'State': {'Running': True}}
        self.images = {'py-bench:latest', 'py-bench:fixture', 'dev-bench-base:latest', 'unrelated:latest'}
        self.containers = [self.container]
        self.calls = []
        self.addCleanup(patch.stopall)
        patch.object(components, 'ROOT', self.root).start()
        patch.dict(os.environ, {'USER': 'fixture', 'DOCKER_HOST': 'unix:///fixture.sock'}).start()
        patch.object(components, 'docker_inventory', side_effect=lambda env=None: (self.images.copy(), self.containers.copy())).start()
        def apply(argv, env=None):
            self.calls.append(argv)
            if argv[1:3] == ['container', 'rm']: self.containers = []
            if argv[1:3] == ['image', 'rm']: self.images -= set(argv[3:])
        patch.object(components, 'apply_command', side_effect=apply).start()

    def test_only_selected_runtime_is_removed_and_local_work_is_preserved(self):
        components.uninstall_bench('pyBench')
        self.assertEqual(self.calls, [['docker', 'container', 'stop', '--time', '10', 'selected'], ['docker', 'container', 'rm', 'selected'], ['docker', 'image', 'rm', 'py-bench:fixture', 'py-bench:latest']])
        self.assertEqual(self.images, {'dev-bench-base:latest', 'unrelated:latest'})
        self.assertEqual(self.note.read_text(), 'keep local work')
        self.assertEqual(components.bench_resources('pyBench', components.docker_inventory()), (set(), []))

    def test_stopped_container_is_removed_without_stop(self):
        self.container['State']['Running'] = False
        components.uninstall_bench('pyBench')
        self.assertFalse(any('stop' in command for command in self.calls))

    def test_foreign_container_with_same_name_blocks_removal(self):
        self.container['Config']['Labels']['com.docker.compose.project.working_dir'] = '/other/project'
        with self.assertRaisesRegex(ValueError, 'another installation'):
            components.uninstall_bench('pyBench')
        self.assertEqual(self.calls, [])

    def test_other_container_using_image_is_preserved(self):
        self.containers.append({'Id': 'other', 'Name': '/other', 'Config': {'Image': 'py-bench:latest'}})
        with self.assertRaisesRegex(ValueError, 'Another container'):
            components.uninstall_bench('pyBench')
        self.assertEqual(self.calls, [])

    def test_remote_docker_context_cannot_be_modified(self):
        with patch.dict(os.environ, {'DOCKER_HOST': 'ssh://remote'}):
            with self.assertRaisesRegex(ValueError, 'local Docker socket'):
                components.uninstall_bench('pyBench')
        self.assertEqual(self.calls, [])

    def test_explicit_context_overrides_a_local_host_environment(self):
        with patch.dict(os.environ, {'DOCKER_CONTEXT': 'remote', 'DOCKER_HOST': 'unix:///fixture.sock'}), patch.object(components, 'read_command', return_value=subprocess.CompletedProcess([], 0, 'ssh://remote')) as read:
            with self.assertRaisesRegex(ValueError, 'local Docker socket'):
                components.uninstall_bench('pyBench')
            self.assertEqual(read.call_args.args[0][:4], ['docker', 'context', 'inspect', 'remote'])
        self.assertEqual(self.calls, [])

    def test_symlink_checkout_cannot_claim_another_runtime(self):
        target = self.root / 'other-project'; target.mkdir()
        self.checkout.rename(self.root / 'saved-checkout')
        self.checkout.symlink_to(target, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, 'symlink'):
            components.uninstall_bench('pyBench')
        self.assertEqual(self.calls, [])

    def test_repeated_removal_is_an_idempotent_noop(self):
        self.images = {'dev-bench-base:latest'}; self.containers = []
        components.uninstall_bench('pyBench')
        self.assertEqual(self.calls, [])

    def test_base_image_only_is_not_reported_as_a_complete_install(self):
        self.containers = []; self.images = {'py-bench:latest', 'dev-bench-base:latest'}
        with contextlib.redirect_stdout(io.StringIO()) as output:
            components.bench_statuses()
        self.assertEqual(output.getvalue(), 'pyBench\timage only\n')
        self.images.add('py-bench:fixture')
        with contextlib.redirect_stdout(io.StringIO()) as output:
            components.bench_statuses()
        self.assertEqual(output.getvalue(), 'pyBench\tinstalled\n')


class SnapshotRecoveryTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name).resolve()
        (self.root / 'config').mkdir()
        self.addCleanup(patch.stopall)
        patch.object(components, 'ROOT', self.root).start()
        patch.object(components.Path, 'home', return_value=self.root).start()
        patch.dict(os.environ, DOCKER_HOST='unix:///fixture.sock', DOCKER_CONTEXT='').start()
        self.image_id = 'sha256:' + 'a' * 64
        self.inspect = patch.object(components, 'read_command', return_value=subprocess.CompletedProcess(
            [], 0, self.image_id + '\n', '')).start()
        self.apply = patch.object(components, 'apply_command', side_effect=AssertionError('Docker mutation')).start()

    def fixture(self, name, repo):
        path = self.root / 'sysBenches' / name / 'devcontainer.example'
        path.mkdir(parents=True, exist_ok=True)
        (self.root / 'config/bench-config.json').write_text(json.dumps({
            'benches': {name: {'path': 'sysBenches/' + name}}
        }))
        suffix = '1' * 12
        tag = f'localhost/openbenches-local-state/{repo}:before-path-change-{suffix}'
        base = path / 'docker-compose.yml'
        migration = self.root / f'docker-compose.openbenches.{repo}.{suffix}.yml'
        pin = self.root / f'docker-compose.openbenches-state.{repo}.{suffix}.json'
        base.touch()
        migration.write_text(f"services:\n  {repo}:\n    image: original\n")
        pin.write_text(json.dumps({'services': {repo: {'image': tag}}}))
        row = {'Id': 'b' * 64, 'Name': '/' + repo, 'Image': self.image_id, 'Config': {'Image': tag, 'Labels': {
            'com.docker.compose.project': 'sys-benches', 'com.docker.compose.service': repo,
            'com.docker.compose.project.working_dir': str(path),
            'com.docker.compose.project.config_files': ','.join(map(str, (base, migration, pin))),
        }}, 'HostConfig': {'RestartPolicy': {'Name': 'no'}},
            'State': {'Status': 'created', 'Running': False}, 'Mounts': [{'Name': 'retained-data'}]}
        patch.object(components, 'docker_inventory', return_value=({tag}, [row])).start()
        self.by_name = patch.object(components, 'inspect_snapshot', return_value=row).start()
        return row, pin

    def status(self):
        with contextlib.redirect_stdout(io.StringIO()) as output:
            components.bench_statuses()
        return output.getvalue().split('\t')[1].strip()

    @unittest.skipUnless(os.name == 'posix', 'private receipt permissions are a POSIX contract')
    def test_recover_both_stopped_benches_without_mutating_docker(self):
        for name, repo in components.SNAPSHOT_BENCHES.items():
            with self.subTest(bench=name):
                row, pin = self.fixture(name, repo)
                before = json.dumps(row)
                self.assertEqual(self.status(), 'snapshot recoverable')
                components.recover_bench(name)
                self.assertEqual(self.status(), 'snapshot preserved')
                record = components.recovery_record(components.snapshot_evidence(name, row, {}))
                inode = record.stat().st_ino
                components.recover_bench(name)
                self.assertEqual(record.stat().st_ino, inode)
                self.assertEqual(json.dumps(row), before)
                self.assertTrue(pin.is_file())
                with self.assertRaisesRegex(ValueError, 'another installation'):
                    components.uninstall_bench(name)
                row['Id'] = 'c' * 64
                self.assertEqual(self.status(), 'snapshot recoverable', 'a replacement must not inherit the record')
        self.apply.assert_not_called()

    def moved(self, name="cloudBench"):
        if os.name != "posix":
            self.skipTest("private imports require POSIX permissions")
        repo = components.SNAPSHOT_BENCHES[name]
        row, pin = self.fixture(name, repo)
        row["State"] = {"Status": "running", "Running": True}
        folder = self.root / ".local/state/openbenches/snapshot-import"
        folder.mkdir(mode=0o700, parents=True, exist_ok=True)
        yaml = next(self.root.glob(f"docker-compose.openbenches.{repo}.*.yml"))
        yaml.write_text(f"services:\n  '{repo}':\n    environment:\n      - PRIVATE_TEST=redacted\n")
        for path in (pin, yaml):
            path.chmod(0o600)
            path.rename(folder / path.name)
        return row, pin, folder / pin.name, folder / yaml.name

    def test_metadata_repair_survives_loss_of_import_without_docker_changes(self):
        for name in components.SNAPSHOT_BENCHES:
            with self.subTest(name=name):
                row, _, pin, yaml = self.moved(name)
                before = json.dumps(row)
                self.assertEqual(self.status(), "snapshot missing")
                components.repair_bench(name)
                self.assertEqual(self.status(), "snapshot verified")
                self.assertEqual(json.dumps(row), before)
                receipt = next(components.snapshot_directory("snapshot-records").glob(f"{name}.*.json"))
                self.assertEqual(receipt.stat().st_mode & 0o777, 0o600)
                self.assertNotIn("PRIVATE_TEST", receipt.read_text())
                inode = receipt.stat().st_ino
                pin.unlink()
                yaml.unlink()
                components.repair_bench(name)
                self.assertEqual(receipt.stat().st_ino, inode)
                self.assertEqual(self.status(), "snapshot verified")
                with self.assertRaisesRegex(ValueError, "No stopped"):
                    components.recover_bench(name)
                with self.assertRaisesRegex(ValueError, "another installation"):
                    components.uninstall_bench(name)
                row["Id"] = "d" * 64
                self.assertEqual(self.status(), "snapshot missing")
                with self.assertRaises(ValueError):
                    components.repair_bench(name)
        self.apply.assert_not_called()

    def test_bad_pin_and_wrong_service_are_not_repaired(self):
        row, original, pin, yaml = self.moved()
        original.write_text("{}")
        self.assertEqual(self.status(), "snapshot unverified")
        with self.assertRaises(ValueError):
            components.repair_bench("cloudBench")
        original.unlink()
        yaml.write_text("services:\n  other:\n    image: other\n")
        with self.assertRaises(ValueError):
            components.repair_bench("cloudBench")
        yaml.write_text("services:\n  cloud-bench:\n    image: example\n")
        pin.write_text("{}")
        with self.assertRaises(ValueError):
            components.repair_bench("cloudBench")
        self.assertEqual(self.status(), "snapshot missing")
        row["Config"]["Labels"]["com.docker.compose.project"] = "other"
        self.assertEqual(self.status(), "snapshot unverified")

    def test_receipt_cannot_mask_conflicts_or_image_drift(self):
        row, original, pin, _ = self.moved()
        components.repair_bench("cloudBench")
        original.write_text("{}")
        self.assertEqual(self.status(), "snapshot unverified")
        original.unlink()
        self.inspect.return_value.stdout = "sha256:" + "d" * 64
        self.assertEqual(self.status(), "snapshot unverified")
        with self.assertRaises(ValueError):
            components.repair_bench("cloudBench")

    def test_unsafe_import_is_refused(self):
        _, original, pin, _ = self.moved()
        pin.chmod(0o644)
        with self.assertRaises(ValueError):
            components.repair_bench("cloudBench")
        real = pin.rename(pin.with_suffix(".bak"))
        real.chmod(0o600)
        pin.symlink_to(real)
        with self.assertRaises((ValueError, OSError)):
            components.repair_bench("cloudBench")
        self.assertEqual(self.status(), "snapshot missing")

    def test_original_override_conflict_blocks_import_and_receipts(self):
        _, pin, backup, yaml = self.moved()
        original = self.root / yaml.name
        original.write_text('services:\n  other:\n')
        for with_pin in (False, True):
            if with_pin:
                pin.write_bytes(backup.read_bytes())
            self.assertEqual(self.status(), 'snapshot unverified')
            with self.assertRaisesRegex(ValueError, 'service'):
                components.repair_bench('cloudBench')
        original.unlink()
        components.repair_bench('cloudBench')
        original.write_text('services:\n  other:\n')
        self.assertEqual(self.status(), 'snapshot unverified')

    def test_nested_import_or_receipt_does_not_break_inventory(self):
        _, _, pin, _ = self.moved()
        nested = '[' * 1200 + ']' * 1200
        good = pin.read_bytes()
        pin.write_text(nested)
        with self.assertRaisesRegex(ValueError, 'private backup'):
            components.repair_bench('cloudBench')
        pin.write_bytes(good)
        components.repair_bench('cloudBench')
        next(components.snapshot_directory('snapshot-records').glob('*.json')).write_text(nested)
        self.assertEqual(self.status(), 'snapshot missing')

    @unittest.skipUnless(os.name == 'posix', 'private receipt permissions are a POSIX contract')
    def test_legacy_recovery_survives_loss_of_originals(self):
        row, pin = self.fixture("365Bench", "m365-bench")
        components.recover_bench("365Bench")
        pin.unlink()
        self.assertEqual(self.status(), "snapshot preserved")
        row["Id"] = "e" * 64
        self.assertEqual(self.status(), "snapshot missing")

    @unittest.skipUnless(os.name == 'posix', 'private receipt permissions are a POSIX contract')
    def test_running_original_can_be_recorded_but_not_adopted(self):
        row, pin = self.fixture("365Bench", "m365-bench")
        row["State"] = {"Status": "running", "Running": True}
        self.assertEqual(self.status(), "snapshot protected")
        components.repair_bench("365Bench")
        pin.unlink()
        self.assertEqual(self.status(), "snapshot verified")
        self.apply.assert_not_called()

    def test_repair_rereads_inventory_before_publishing(self):
        row, _, _, _ = self.moved()
        replacement = dict(row, Id="f" * 64)
        components.docker_inventory.side_effect = AssertionError("unexpected global Docker inventory")
        self.by_name.side_effect = [row, replacement]
        with self.assertRaisesRegex(ValueError, "changed"):
            components.repair_bench("cloudBench")
        self.assertFalse(components.snapshot_directory("snapshot-records").exists())

    def test_only_the_named_container_is_inspected(self):
        row = {'Name': '/cloud-bench', 'Config': {'Image': components.SNAPSHOT_PREFIX + 'fixture'}}
        self.inspect.return_value.stdout = json.dumps([row])
        self.assertEqual(components.inspect_snapshot('cloudBench', {}), row)
        self.inspect.assert_called_once_with(['docker', 'container', 'inspect', 'cloud-bench'], env={})

    def test_oversized_and_symlinked_imports_are_not_used(self):
        _, _, pin, override = self.moved()
        override.write_text("services:\n  cloud-bench:\n" + " " * 65536)
        with self.assertRaises(ValueError):
            components.repair_bench("cloudBench")
        override.write_text("services:\n  cloud-bench:\n    image: old\n")
        directory = pin.parent
        directory.symlink_to(directory.rename(directory.with_name("linked")))
        with self.assertRaises(ValueError):
            components.repair_bench("cloudBench")

    def test_tools_broker_does_not_resolve_missing_migration_parent(self):
        row, _, _, _ = self.moved()
        labels = row["Config"]["Labels"]
        key = "com.docker.compose.project.config_files"
        base, *records = labels[key].split(",")
        labels[key] = ",".join([base, *(str(self.root / "gone" / Path(p).name) for p in records)])
        session = self.root / "session"
        session.mkdir(mode=0o700)
        spec = importlib.util.spec_from_file_location("broker", ROOT / "tools-container/workbenches_host.py")
        broker = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(broker)

        def host_command(argv, **kwargs):
            if argv[0] == "docker":
                return self.inspect.return_value
            return broker.run(argv, capture_output=True, text=True, **kwargs)

        with patch.object(components, "host", broker), patch.dict(
                os.environ, WORKBENCHES_HOST_RPC=str(session), WORKBENCHES_NATIVE_PATH=os.environ["PATH"]):
            process = subprocess.Popen(["bash", ROOT / "scripts/lib/tools-host-broker.sh", session])
            self.addCleanup(process.wait, timeout=5)
            self.addCleanup(process.terminate)
            for _ in range(200):
                if (session / "alive").exists():
                    break
                time.sleep(0.01)
            self.assertTrue((session / "alive").exists())
            self.inspect.side_effect = host_command
            self.assertEqual(self.status(), "snapshot missing")
            components.repair_bench("cloudBench")
            self.assertEqual(self.status(), "snapshot verified")
            self.inspect.side_effect = OSError("Permission denied")
            self.assertEqual(self.status(), "snapshot unverified")

    def test_foreign_container_copying_snapshot_tag_is_not_adopted(self):
        row, _ = self.fixture('cloudBench', 'cloud-bench')
        row['Config']['Labels']['com.docker.compose.project.working_dir'] = str(self.root)
        self.assertEqual(self.status(), 'snapshot unverified')
        with self.assertRaisesRegex(ValueError, 'checkout'):
            components.recover_bench('cloudBench')
        self.inspect.assert_not_called()
        self.apply.assert_not_called()
        self.assertFalse((self.root / '.local').exists())

    def test_running_snapshot_and_invalid_provenance_are_not_recovered(self):
        row, pin = self.fixture('365Bench', 'm365-bench')
        row['State'] = {'Status': 'running', 'Running': True}
        with self.assertRaisesRegex(ValueError, 'No stopped'):
            components.recover_bench('365Bench')
        row['State'] = {'Status': 'exited', 'Running': False}
        self.inspect.return_value.stdout = 'sha256:' + 'e' * 64
        with self.assertRaisesRegex(ValueError, 'no longer points'):
            components.recover_bench('365Bench')
        pin.write_text('{"services": {}}')
        with self.assertRaisesRegex(ValueError, 'saved migration state'):
            components.recover_bench('365Bench')
        self.apply.assert_not_called()
        self.assertFalse((self.root / '.local').exists())


class TuiAndWindowsTests(unittest.TestCase):
    def test_refresh_preserves_pending_selection(self):
        with tempfile.TemporaryDirectory() as temporary:
            env = dict(os.environ, WORKBENCHES_SETUP_LOG_FILE=str(Path(temporary) / 'ui.log'))
            command = f'''source "{ROOT}/scripts/interactive-setup.sh"
init_components
component_status[codex_cli]=installed
component_checked[codex_cli]=true
component_action[codex_cli]=update
refresh_component_statuses() {{ component_status[codex_cli]='needs creds'; }}
draw_ui() {{ :; }}
handle_input
printf '%s:%s:%s' "${{component_checked[codex_cli]}}" "${{component_action[codex_cli]}}" "${{component_status[codex_cli]}}"
'''
            result = subprocess.run(['bash', '-c', command], env=env, input='R', capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, 'true:update:needs creds')

    def test_configured_actions_are_reconfigured_without_deleting_data(self):
        with tempfile.TemporaryDirectory() as temporary:
            env = dict(os.environ, WORKBENCHES_SETUP_LOG_FILE=str(Path(temporary) / 'ui.log'))
            command = f'''source "{ROOT}/scripts/interactive-setup.sh"
init_components
component_status[host_shell]=configured
CURRENT_SECTION=2
for current_selection in "${{!tool_items[@]}}"; do
    [[ "${{tool_items[$current_selection]}}" != host_shell ]] || break
done
handle_input; handle_input
printf '%s:%s' "${{component_checked[host_shell]}}" "${{component_action[host_shell]}}"
'''
            result = subprocess.run(['bash', '-c', command], env=env, input=' D', capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, 'true:install')

    def test_windows_removal_uses_exact_package_and_propagates_failure(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary); log = directory / 'commands'
            binary = directory / 'powershell.exe'
            binary.write_text('#!/bin/bash\nprintf "%s\\n" "$*" >> "$TEST_LOG"\nexit "$TEST_WINDOWS_EXIT"\n')
            binary.chmod(0o755)
            for status, expected in ((0, 0), (7, 1)):
                env = dict(os.environ, WSL_DISTRO_NAME='fixture', TEST_LOG=str(log),
                           TEST_WINDOWS_EXIT=str(status), WORKBENCH_LOG_FILE=str(directory / 'windows.log'),
                           PATH=str(directory) + ':' + os.environ['PATH'])
                result = subprocess.run(['bash', str(ROOT / 'scripts/setup-windows-tools.sh'), '--uninstall', 'wave'],
                                        env=env, capture_output=True, text=True, timeout=10)
                self.assertEqual(result.returncode, expected, result.stdout + result.stderr)
                command = log.read_text()
                self.assertIn("uninstall --exact --id 'CommandLine.Wave'", command)
                self.assertIn('exit $LASTEXITCODE', command)


if __name__ == '__main__':
    unittest.main()
