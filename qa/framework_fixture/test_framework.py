"""No suite execution, credentials, evidence uploads or runner access."""
import runpy
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'scripts'))
import release_validation as rv

NOW = 200000
VERSION = (ROOT / 'VERSION').read_text().strip()
RUN = dict(runId="synthetic", attempt="1", repository="offline", automationCommit="b" * 40)
IDENTITY = dict(commit="a" * 40, version=VERSION, ref="release/1.7.0",
                lockSha256=rv.digest(ROOT / 'config/release-lock.json'),
                manifestSha256=rv.digest(rv.DEFAULT_MANIFEST))


class ReleaseFramework(unittest.TestCase):
    def setUp(self):
        self.manifest = rv.load_manifest()
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.reports = Path(temp.name)
        context = patch.object(rv, 'context', return_value=RUN)
        context.start()
        self.addCleanup(context.stop)

    def test_dev_and_stable_keep_all_17_gates(self):
        self.assertEqual(rv.version(VERSION)[:2], (1, 7))
        self.assertEqual(rv.read(ROOT / 'config/release-lock.json')['version'], VERSION)
        self.assertEqual(self.manifest['maxAgeSeconds'], 86400)
        for version in (VERSION, '1.7.0'):
            suites = rv.selected(self.manifest, version, 'release')
            external = {n for n, s in suites.items() if s['kind'] == 'external'}
            self.assertEqual(external, {'arch-native', 'wsl-native', 'github-live',
                                        'company-live', 'provider-live', 'device-live'})
            self.assertEqual(len(suites) - len(external), 13)
            self.assertEqual(suites['device-ssh']['kind'], 'hosted')
            self.assertEqual(sum(len(rv.cases(suites[n], version)) for n in external), 46)
            self.assertFalse(rv.release_waivers(self.manifest, version, 'release'))
            for suite in suites.values():
                ids = rv.cases(suite, version)
                for command in suite.get('commands', []):
                    if command['id'] in ids:
                        for arg in command['argv']:
                            if arg.endswith(('.py', '.sh', '.yml', '.yaml')):
                                self.assertTrue((ROOT / arg).is_file(), arg)

    def seed(self, mode='release'):
        for name, suite in rv.selected(self.manifest, VERSION, mode).items():
            report = rv.base_report(name, IDENTITY)
            report.update(startedAt=NOW-100, finishedAt=NOW, status='passed',
                          cleanup='passed', reason='complete',
                          cases=[dict(id=k, status='passed') for k in rv.cases(suite, VERSION)])
            rv.atomic(self.reports / (name + '.json'), report)

    def gate(self, mode='release'):
        with patch.object(rv, 'source', return_value=IDENTITY):
            return rv.gate(ROOT, rv.DEFAULT_MANIFEST, self.reports, mode, now=NOW)

    def test_hosted_only_is_never_release_acceptance(self):
        self.seed('fixtures')
        result = self.gate('fixtures')
        self.assertEqual(result['status'], 'passed')
        self.assertFalse(result['publishable'])
        self.assertEqual(len(self.gate()['errors']), 6)

    def test_preflight_requires_a_trusted_source_and_idle_matching_workers(self):
        preflight = runpy.run_path(str(ROOT / 'scripts/release-qa-preflight.py'))
        with patch.object(rv, 'source', return_value=IDENTITY):
            plan = rv.plan(ROOT, rv.DEFAULT_MANIFEST, 'release')
        refs = {'branches/main': {'commit': {'sha': 'd' * 40}},
                'branches/release%2F1.7.0': {'commit': {'sha': IDENTITY['commit']}}}
        self.assertFalse(preflight['trusted_source'](plan, refs.get))
        refs['branches/release%2F1.7.0']['protected'] = True
        self.assertTrue(preflight['trusted_source'](plan, refs.get))
        fleet = [dict(status='online', busy=False, labels=[dict(name=x) for x in s['labels']])
                 for s in plan['external']]
        ready = preflight['readiness']
        self.assertEqual(ready(plan, fleet, True), (plan['external'], []))
        # These jobs run serially; a capability can serve successive jobs
        # after reset. Unknown availability, however, is not idle.
        desktop = next(r for r in fleet if {'name': 'desktop'} in r['labels'])
        self.assertEqual([s['suite'] for s in ready(plan, [desktop], True)[0]],
                         ['github-live', 'company-live', 'device-live'])
        for busy in (None, 0, 'false'):
            self.assertFalse(ready(plan, [dict(desktop, busy=busy)], True)[0])
        del desktop['busy']
        self.assertFalse(ready(plan, [desktop], True)[0])
        for workers, configured in ((fleet, False), ([], True),
                                    ([dict(r, busy=True) for r in fleet], True)):
            matched, blocked = ready(plan, workers, configured)
            self.assertEqual(matched, [])
            self.assertEqual(len(blocked), 6)
            self.assertTrue(all(r['status'] == 'blocked' for r in blocked))

    def test_hosted_job_does_not_reset_protected_queue_watchdog(self):
        stalled = runpy.run_path(str(ROOT / 'scripts/release-qa-watchdog.py'))['stalled']
        hosted = dict(name='Hosted QA (source)', status='in_progress')
        job = dict(name='Protected QA (device-live)', status='queued')
        self.assertEqual(stalled([hosted, job]), 'waiting')
        self.assertEqual(stalled([dict(job, status='in_progress')]), 'active')
        self.assertEqual(stalled([dict(job, status='completed')]), 'finished')

    def test_wrong_attempt_age_cleanup_case_order_and_source_are_refused(self):
        self.seed()
        self.assertTrue(self.gate()['publishable'])
        file = self.reports / 'device-live.json'
        good = rv.read(file)
        for change, reason in [
            (dict(run=dict(RUN, attempt="2")), 'wrong_source_or_run'),
            (dict(source=dict(IDENTITY, commit="d" * 40)), 'wrong_source_or_run'),
            (dict(startedAt=NOW-86401), 'stale_or_invalid_time'),
            (dict(cleanup='failed'), 'not_passed'),
            (dict(cases=good['cases'][1:]), 'incomplete_cases'),
            (dict(cases=good['cases'][::-1]), 'incomplete_cases'),
        ]:
            with self.subTest(reason=reason):
                rv.atomic(file, dict(good, **change))
                result = self.gate()
                self.assertFalse(result['publishable'])
                self.assertEqual(result['errors'], [dict(suite='device-live', reason=reason)])

    def test_ambiguous_evidence_is_not_a_pass(self):
        self.seed()
        file = self.reports / 'device-live.json'
        original = file.read_text()
        file.write_text('{"cleanup":"failed",' + original[1:])
        with self.assertRaisesRegex(rv.ValidationError, 'duplicate_json_field'):
            self.gate()

    def test_boolean_is_not_a_schema_version(self):
        manifest = self.reports / 'manifest.input'
        rv.atomic(manifest, dict(self.manifest, schemaVersion=True))
        with self.assertRaisesRegex(rv.ValidationError, 'invalid_manifest'):
            rv.load_manifest(manifest)
        self.seed()
        file = self.reports / 'device-live.json'
        rv.atomic(file, dict(rv.read(file), schemaVersion=True))
        result = self.gate()
        self.assertFalse(result['publishable'])
        self.assertEqual(result['errors'], [dict(suite='device-live', reason='invalid_schema_version')])
