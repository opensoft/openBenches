"""Offline only: build synthetic candidates in throwaway, remote-free Git repos."""
from dataclasses import replace
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from planner import plan
from simulation import Pins, Station


class CandidateTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.repo = Path(temporary.name)
        self.git('init', '-q')
        (self.repo / 'config').mkdir()
        self.manifest = self.repo / 'config/release-tests.json'
        self.manifest.write_bytes((HERE.parents[1] / 'config/release-tests.json').read_bytes())

    def git(self, *args):
        return subprocess.check_output(
            ['git', '-C', str(self.repo), '-c', 'user.name=Fixture',
             '-c', 'user.email=fixture@example.test', '-c', 'commit.gpgsign=false',
             '-c', 'core.hooksPath=/dev/null', *args], text=True).strip()

    def snapshot(self, version, locked=None):
        (self.repo / 'VERSION').write_text(version)
        (self.repo / 'config/release-lock.json').write_text(json.dumps({'version': locked or version}))
        self.git('add', '.')
        self.git('commit', '-qm', 'fixture')
        return self.git('rev-parse', 'HEAD')

    def test_two_commits_not_the_working_tree(self):
        first = self.snapshot('1.6.2')
        second = self.snapshot('1.7.0')
        self.manifest.write_text('not json')
        old = plan(self.repo, first, '1.6.2')
        new = plan(self.repo, second, '1.7.0')
        self.assertEqual(old['waived'], ['arch-native'])
        self.assertEqual(new['waived'], [])
        suites = {s['suite'] for s in new['suites']}
        self.assertEqual(suites - {s['suite'] for s in old['suites']},
                         {'device-ssh', 'device-live', 'arch-native'})
        self.assertFalse(new['releaseEligible'])
        self.assertNotIn('argv', json.dumps(new))
        self.assertNotEqual(old['lockSha256'], new['lockSha256'])
        self.assertEqual(old['manifestSha256'], new['manifestSha256'])

    def test_reject_unexpected_output_identifiers(self):
        data = json.loads(self.manifest.read_text())
        data['suites']['arch-native']['cases'][0] = 'untrusted\\nmessage'
        self.manifest.write_text(json.dumps(data))
        with self.assertRaisesRegex(ValueError, 'identifier'):
            plan(self.repo, self.snapshot('1.7.0'), '1.7.0')

    def test_simulate_protected_sequence_without_a_dispatcher(self):
        candidate = plan(self.repo, self.snapshot('1.7.0'), '1.7.0')
        pins = Pins.bind(candidate, 'd'*64, 'e'*64, 'f'*64)
        worker = Station(pins)
        external = [s['suite'] for s in candidate['suites'] if s['kind'] == 'external']
        worker.reserve(candidate, pins, 'demo', 0, suitable=True, consent=external)
        worker.start(1)
        for suite in external:
            self.assertEqual(worker.checkpoint.suite, suite)
            worker.resume(worker.checkpoint, 2, authorized=True)
            worker.complete('demo', suite, 2)
        self.assertEqual(worker.phase, 'cleanup')
        result = worker.verify_cleanup('demo', remaining=[], restored=True)
        self.assertFalse(result['releaseEligible'])

    def test_refuse_mutable_refs_wrong_version_or_lock_and_symlink(self):
        commit = self.snapshot('1.7.0')
        for ref, version in [('HEAD', '1.7.0'), (commit[:8], '1.7.0'), (commit, '1.6.2')]:
            with self.subTest(ref=ref), self.assertRaises(ValueError):
                plan(self.repo, ref, version)
        with self.assertRaises(ValueError):
            plan(self.repo, self.snapshot('1.7.0', '1.6.2'), '1.7.0')
        self.manifest.unlink()
        self.manifest.symlink_to('../VERSION')
        with self.assertRaisesRegex(ValueError, 'invalid candidate file'):
            plan(self.repo, self.snapshot('1.7.0'), '1.7.0')


class LifecycleTests(unittest.TestCase):
    def setUp(self):
        self.plan = {'suites': [{'kind': 'external', 'suite': name}
                                for name in ('wsl-native', 'github-live')],
                     'maxAgeSeconds': 600}
        self.pins = Pins.bind(self.plan, 'a'*64, 'b'*64, 'c'*64)
        self.station = Station(self.pins)

    def reserve(self, attempt='one', suitable=True):
        self.station.reserve(self.plan, self.pins, attempt, 0, suitable=suitable,
                             consent=['github-live'])

    def waiting(self):
        self.reserve()
        self.station.start(1)
        self.station.complete('one', 'wsl-native', 2)
        self.assertEqual(self.station.phase, 'needs-operator')
        return self.station.checkpoint

    def cleanup(self):
        return self.station.verify_cleanup('one', remaining=[], restored=True)

    def test_notification_alone_cannot_resume_or_replay(self):
        checkpoint = self.waiting()
        with self.assertRaises(ValueError):
            self.station.complete('one', 'github-live', 3)
        with self.assertRaises(ValueError):
            self.station.resume(replace(checkpoint, attempt='other'), 4, authorized=True)
        self.station.resume(checkpoint, 5, authorized=True)
        with self.assertRaises(ValueError):
            self.station.resume(checkpoint, 6, authorized=True)
        self.station.complete('one', 'github-live', 7)
        self.assertEqual(self.cleanup(), {'mode': 'simulation', 'releaseEligible': False,
                                         'cleanupVerified': True, 'allSuitesSimulated': True})

    def test_timeout_requires_verified_cleanup_before_reallocation(self):
        checkpoint = self.waiting()
        with self.assertRaises(ValueError):
            self.station.resume(checkpoint, checkpoint.expires, authorized=True)
        for remaining, restored in [(['key'], True), ([], False), (None, True)]:
            with self.assertRaises(ValueError):
                self.station.verify_cleanup('one', remaining=remaining, restored=restored)
            with self.assertRaises(ValueError):
                self.reserve('two')
        self.assertFalse(self.cleanup()['allSuitesSimulated'])
        with self.assertRaises(ValueError):
            self.reserve()
        self.reserve('two')

    def test_missing_consent_policy_blocks_reservation(self):
        with self.assertRaisesRegex(ValueError, 'consent scope'):
            self.station.reserve(self.plan, self.pins, 'demo', 0, suitable=True, consent=[])
        self.assertEqual(self.station.phase, 'idle')

    def test_pin_drift_does_not_prevent_cleanup_or_count_as_complete(self):
        self.station.resume(self.waiting(), 3, authorized=True)
        self.station.complete('one', 'github-live', 4)
        self.station.observed = replace(self.pins, worker='d'*64)
        self.assertFalse(self.cleanup()['allSuitesSimulated'])
        self.assertEqual(self.station.phase, 'idle')

    def test_controller_loss_while_reserved(self):
        self.reserve()
        with self.assertRaises(ValueError):
            self.reserve('other')
        self.station.abort()
        self.assertFalse(self.cleanup()['allSuitesSimulated'])

    def test_reject_clock_rollback_and_denial(self):
        for now, authorized in [(1, True), (3, False)]:
            checkpoint = self.waiting()
            with self.assertRaises(ValueError):
                self.station.resume(checkpoint, now, authorized=authorized)
            self.assertFalse(self.cleanup()['allSuitesSimulated'])
            self.station = Station(self.pins)

    def test_wrong_attempt_order_and_expiry(self):
        self.reserve()
        self.station.start(1)
        for attempt, suite in [('two', 'wsl-native'), ('one', 'github-live')]:
            with self.assertRaises(ValueError):
                self.station.complete(attempt, suite, 2)
        with self.assertRaises(ValueError):
            self.station.complete('one', 'wsl-native', 600)
        self.assertFalse(self.cleanup()['allSuitesSimulated'])

    def test_drift_after_reservation_or_mutated_plan(self):
        with self.assertRaises(ValueError):
            self.reserve(suitable=False)
        self.reserve()
        self.station.observed = replace(self.pins, image='d'*64)
        with self.assertRaises(ValueError):
            self.station.start(1)
        self.assertFalse(self.cleanup()['allSuitesSimulated'])
        self.station.observed = self.pins
        self.plan['suites'].pop()
        with self.assertRaises(ValueError):
            self.reserve('two')


if __name__ == '__main__':
    unittest.main()
