"""Cross-check the fixture against the shipped KVM controller, with host I/O mocked."""
from contextlib import ExitStack, redirect_stdout
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(HERE))
from worker import Job


def load(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / 'qa/release' / name)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class KvmParity(unittest.TestCase):
    def setUp(self):
        stack = ExitStack()
        self.addCleanup(stack.close)
        root = Path(stack.enter_context(tempfile.TemporaryDirectory()))
        self.state = root / 'job'
        self.golden = root / 'golden'
        self.golden.mkdir()
        (self.golden / 'prepared.json').write_text(json.dumps(
            {'state': 'prepared-not-registered', 'cleanup': 'vm-stopped'}))
        (self.golden / 'known_hosts').write_text('fixture ssh-ed25519 Zml4dHVyZQ==')
        self.controller = load('run-native-arch.py')
        self.vm = stack.enter_context(patch.object(self.controller, 'VM', autospec=True))
        self.vm.port.return_value = 1234
        self.vm.ssh.return_value = ['fixture']
        self.vm.launch.return_value.poll.return_value = None
        self.vm.launch.return_value.wait.return_value = 0
        stack.enter_context(patch.object(self.controller, 'os')).access.return_value = True
        stack.enter_context(patch.object(self.controller, 'native_capacity_available', return_value=True))
        for name in ('fresh_identity', 'prepare_native_overlay', 'prepare_native_swap'):
            stack.enter_context(patch.object(self.controller, name))
        stack.enter_context(patch.object(self.controller, 'stage', side_effect=self.stage))
        self.process = stack.enter_context(patch.object(self.controller, 'subprocess'))
        self.process.TimeoutExpired = subprocess.TimeoutExpired
        self.process.run.side_effect = self.fake_command
        self.timed_out = False

    @staticmethod
    def stage(state, manifest, repo, name):
        manifest[name + 'Commit'] = 'f' * 40

    def fake_command(self, args, **options):
        if args[0] == 'cp':
            Path(args[-1]).touch()
        elif self.timed_out and '--suite arch-native' in args[-1]:
            raise subprocess.TimeoutExpired('fixture', 1)
        return subprocess.CompletedProcess(args, 0, stdout=b'{"status":"passed"}')

    def exercise(self):
        with redirect_stdout(io.StringIO()):
            return self.controller.run(self.golden, self.state, ROOT, ROOT)

    def test_passing_disposal_and_capacity(self):
        self.assertEqual(self.exercise(), 0)
        self.vm.stop.assert_called_once()
        manifest = self.vm.launch.call_args.args[1]
        self.assertIs(manifest['registeredRunner'], False)
        self.assertEqual(manifest['memoryMiB'], Job.memory_mib)
        self.assertEqual(manifest['swapMiB'], Job.swap_mib)
        self.assertFalse((self.state / 'ssh-key').exists())
        self.assertFalse((self.state / 'qa.qcow2').exists())

    def test_timeout_stops_vm_but_private_failed_disk_is_not_clean(self):
        self.timed_out = True
        with self.assertRaises(subprocess.TimeoutExpired):
            self.exercise()
        self.vm.stop.assert_called_once()
        self.vm.launch.return_value.terminate.assert_called_once()
        manifest = self.vm.stop.call_args.args[1]
        self.assertEqual(manifest['disposal'], 'private-failed-disk-retained')
        self.assertTrue((self.state / 'qa.qcow2').exists())


if __name__ == '__main__':
    unittest.main()
