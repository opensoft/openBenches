"""Exercise both simulated host profiles without a VM, SSH client or runner."""
from dataclasses import replace
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import Mock

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from worker import CASES, GuestReport, Inspection, Profile, allocate, simulate

MANIFEST = json.loads((HERE.parents[1] / 'config/release-tests.json').read_text())
SOURCE = 'a' * 64
GOLDEN = 'b' * 64
PREPARED = {'schemaVersion': 1, 'state': 'prepared-not-registered',
            'imageSha256': SOURCE, 'registeredRunner': False, 'cleanup': 'vm-stopped'}
KVM = Profile('kvm', 'qcow2', 'arch', 18432, 2048, 80, True, True)
HYPERV = Profile('hyper-v', 'vhdx', 'arch', 20480, 4096, 80, True, True)


def new_job(profile=KVM, manifest=MANIFEST, prepared=PREPARED, observed=GOLDEN):
    return allocate(profile, manifest, prepared, SOURCE, GOLDEN, observed)


class FakeHost:
    def __init__(self):
        self.disks = set()
        self.running = set()
        self.keys = set()
        self.golden = GOLDEN
        self.clock = Mock(return_value=0)
        self.guest_ready = Mock(side_effect=self.report)
        self.perform = Mock(return_value=True)

    @staticmethod
    def report(job):
        return GuestReport(job.reset_id, job.disk, job.host_key_id, job.operator_key_id,
                           'arch', 16384, 8192, 80, marker=True, tools_verified=True,
                           private_docker=True, restricted_network=True)

    def boot_copy(self, job):
        self.disks.add(job.disk)
        self.running.add(job.reset_id)
        self.keys.update([job.host_key_id, job.operator_key_id])

    def dispose(self, job):
        self.running.discard(job.reset_id)
        self.keys.difference_update([job.host_key_id, job.operator_key_id])
        self.disks.discard(job.disk)

    def inspect(self, job):
        return Inspection(job.reset_id, self.golden, not self.running,
                          not self.disks, not self.keys, True)


class ArchTests(unittest.TestCase):
    def test_clean_repeat_for_each_backend(self):
        for profile in (KVM, HYPERV):
            host = FakeHost()
            first, second = new_job(profile), new_job(profile)
            for field in ('reset_id', 'disk', 'host_key_id', 'operator_key_id'):
                self.assertNotEqual(getattr(first, field), getattr(second, field))
            for job in (first, second):
                self.assertTrue(job.disk.endswith('.' + profile.format))
                self.assertEqual((job.memory_mib, job.swap_mib), (16384, 8192))
                result = simulate(job, host)
                self.assertEqual(result['outcome'], 'simulated')
                self.assertEqual(result['completed'], list(CASES))
                self.assertFalse(result['releaseEligible'])
                self.assertEqual(host.golden, GOLDEN)
                self.assertFalse(host.running or host.disks or host.keys)

    def test_unsuitable_profile(self):
        for change in ({'guest': 'wsl'}, {'guest': 'ubuntu'}, {'backend': 'docker'},
                       {'format': 'vhdx'}, {'capacity_mib': 18431}, {'free_gib': 79},
                       {'host_reserve_mib': 0}, {'available': False}, {'isolated': 1}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                new_job(replace(KVM, **change))

    def test_refuse_unknown_or_mutated_golden(self):
        for change in ({'state': 'running'}, {'cleanup': None}, {'imageSha256': GOLDEN},
                       {'registeredRunner': True}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                new_job(prepared={**PREPARED, **change})
        with self.assertRaises(ValueError):
            new_job(observed=SOURCE)

    def test_reject_partial_or_untrusted_suite(self):
        suite = MANIFEST['suites']['arch-native']
        for change in ({'cases': list(CASES[:-1])}, {'timeoutSeconds': True},
                       {'labels': ['arch']}, {'kind': 'hosted'}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                new_job(manifest={'suites': {'arch-native': {**suite, **change}}})

    def test_cancellation_and_timeout(self):
        for fault, expected in [(InterruptedError, 'cancelled'), (TimeoutError, 'timeout')]:
            host = FakeHost()
            host.perform.side_effect = [True, fault()]
            result = simulate(new_job(), host)
            self.assertEqual(result['outcome'], expected)
            self.assertEqual(result['completed'], ['fresh-install'])
            self.assertTrue(result['cleanupVerified'])
            self.assertFalse(host.running or host.disks or host.keys)

    def test_deadline_includes_boot_and_disposes_on_late_result(self):
        job, host = new_job(), FakeHost()
        host.clock.side_effect = [0, 1, job.timeout]
        result = simulate(job, host)
        self.assertEqual(result['outcome'], 'timeout')
        self.assertEqual(result['completed'], [])
        self.assertFalse(host.running or host.disks or host.keys)

    def test_reject_bad_guest_and_still_dispose(self):
        host = FakeHost()
        host.guest_ready = Mock(return_value=True)
        with self.assertRaisesRegex(ValueError, 'guest'):
            simulate(new_job(), host)
        host.perform.assert_not_called()
        self.assertFalse(host.running or host.disks or host.keys)

    def test_cleanup_case_is_distinct_from_disposal(self):
        host = FakeHost()
        host.perform.side_effect = [True] * 5 + [False]
        result = simulate(new_job(), host)
        self.assertEqual(result['outcome'], 'case-failed')
        self.assertTrue(result['cleanupVerified'])
        self.assertNotIn('cleanup', result['completed'])

    def test_guest_facts_must_belong_to_this_copy_before_cases(self):
        for profile in (KVM, HYPERV):
            job, old = new_job(profile), new_job(profile)
            for field, value in (
                    ('reset_id', old.reset_id), ('disk', old.disk),
                    ('host_key_id', old.host_key_id), ('operator_key_id', old.operator_key_id),
                    ('guest', 'wsl'), ('memory_mib', 16383), ('swap_mib', 8191),
                    ('disk_gib', 79), ('swap_mib', 8192.0), ('marker', 1),
                    ('tools_verified', False), ('private_docker', False),
                    ('restricted_network', False)):
                host = FakeHost()
                host.guest_ready = Mock(return_value=replace(host.report(job), **{field: value}))
                with self.subTest(profile=profile.backend, field=field):
                    with self.assertRaisesRegex(ValueError, 'guest'):
                        simulate(job, host)
                    host.perform.assert_not_called()
                    self.assertFalse(host.running or host.disks or host.keys)
                    self.assertEqual(host.golden, GOLDEN)

    def test_bad_inspection_fails_even_after_six_successes(self):
        for change in ({'golden_sha256': SOURCE}, {'reset_id': 'old'},
                       {'unregistered': False}, {'stopped': False},
                       {'keys_removed': False}, {'disk_removed': False}):
            host, job = FakeHost(), new_job()
            host.inspect = Mock(return_value=replace(host.inspect(job), **change))
            with self.subTest(change=change), self.assertRaisesRegex(ValueError, 'disposal'):
                simulate(job, host)


if __name__ == '__main__':
    unittest.main()
