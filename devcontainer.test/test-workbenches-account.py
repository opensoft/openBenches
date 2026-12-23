#!/usr/bin/env python3
"""Optional organization login, private session storage, no real accounts."""
import importlib.util
import io
import json
import os
import sys
from pathlib import Path
import tempfile
import time
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'scripts'))
spec = importlib.util.spec_from_file_location('account', ROOT / 'scripts/setup-workbenches-account.py')
account = importlib.util.module_from_spec(spec)
spec.loader.exec_module(account)


class AccountTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(); self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        for name, value in (('CONFIG', self.root / 'account-provider.json'), ('SESSION', self.root / 'account-session.json')):
            p = patch.object(account, name, value); p.start(); self.addCleanup(p.stop)
        p = patch.dict(os.environ, {}, clear=True); p.start(); self.addCleanup(p.stop)
        browser = patch.object(account.webbrowser, 'open', return_value=False)
        self.browser = browser.start(); self.addCleanup(browser.stop)
        self.config = {'issuer': 'https://identity.example/realms/workbenches', 'clientId': 'openworkbenches-cli'}
        self.metadata = {'issuer': self.config['issuer'], **{key: self.config['issuer'] + '/' + key for key in ('device_authorization_endpoint', 'token_endpoint', 'userinfo_endpoint')}}
        self.device = {'verification_uri': 'https://identity.example/device', 'user_code': 'TEST-CODE', 'device_code': 'invalid-fixture-device', 'expires_in': 60, 'interval': 1}
        self.tokens = {'access_token': 'invalid-fixture-token', 'expires_in': 30}

    def test_unconfigured_account_is_optional_and_contacts_no_server(self):
        with patch.object(account, 'request', side_effect=AssertionError('unexpected network')):
            self.assertEqual(account.status(), 'not configured')
            with patch('builtins.input', return_value=''):
                self.assertEqual(account.main(), 0)
        self.assertFalse(account.SESSION.exists())

    def test_menu_skips_without_login_or_configuration(self):
        for answers in ('\n', '3\n', '1\n3\n', 'invalid\n3\n'):
            with (
                self.subTest(answers=answers),
                patch('sys.stdin', io.StringIO(answers)),
                patch('sys.stdout', new_callable=io.StringIO) as output,
                patch.object(account, 'request', side_effect=AssertionError('unexpected network')),
            ):
                self.assertEqual(account.main(), 0)
                text = output.getvalue()
                self.assertIn('1. Opensoft (disabled)', text)
                self.assertIn('2. Another organization', text)
                self.assertIn('3. Skip sign-in', text)
                self.assertNotIn('Realm HTTPS URL', text)
                self.assertIn('Account setup skipped', text)
                if answers.startswith('1'):
                    self.assertIn('not yet verified', text)
                if answers.startswith('invalid'):
                    self.assertIn('Choose 2 or 3', text)
                self.assertFalse(account.CONFIG.exists())
                self.assertFalse(account.SESSION.exists())
                self.browser.assert_not_called()

    def test_preview_without_a_settings_directory_can_still_skip(self):
        with patch.object(account, 'CONFIG', Path(os.devnull) / 'account-provider.json'):
            self.connect(['1', '3']).assert_not_called()
        self.assertFalse(account.SESSION.exists())

    def test_noninteractive_configured_account_bypasses_menu(self):
        account.write_private(account.CONFIG, self.config)
        with (
            patch('sys.stdin.isatty', return_value=False),
            patch('builtins.input', side_effect=AssertionError('unexpected prompt')),
            patch.object(account, 'login', return_value=0) as login,
        ):
            self.assertEqual(account.main(), 0)
        login.assert_called_once_with(self.config, previous=account.CONFIG.read_bytes())

    def test_account_examples_guide_input_but_are_never_defaults(self):
        for answers, show_client in (('\n', False), ('https://identity.example/realms/team\n\n', True)):
            with (
                self.subTest(show_client=show_client),
                patch('sys.stdin', io.StringIO('2\n' + answers)),
                patch('sys.stdout', new_callable=io.StringIO) as output,
                patch.object(account, 'request', side_effect=AssertionError('unexpected network')),
            ):
                self.assertEqual(account.main(), 0)
                text = output.getvalue()
                self.assertIn('Sign in to openBenches', text)
                self.assertIn('administrator', text)
                self.assertLess(text.index('https://keycloak.opensoft.one/realms/opensoft'),
                                text.index('Realm HTTPS URL (Enter skips, Q cancels)'))
                self.assertEqual('Example only: example-org-cli' in text, show_client)
                if show_client:
                    self.assertLess(text.index('not a password or client secret'),
                                    text.index('Public client ID (Enter skips, Q cancels)'))
                self.assertFalse(account.CONFIG.exists())
                self.assertFalse(account.SESSION.exists())
                self.browser.assert_not_called()

    def connect(self, answers, responses=()):
        with (
            patch('sys.stdin.isatty', return_value=True),
            patch('builtins.input', side_effect=answers),
            patch.object(account, 'request', side_effect=responses) as request,
            patch.object(account.time, 'sleep'),
        ):
            self.assertEqual(account.main(), 0)
            return request

    def test_rejected_client_does_not_trap_next_connect(self):
        with self.assertRaisesRegex(ValueError, 'invalid client'):
            self.connect(['2', self.config['issuer'], 'example-org-cli'],
                         [self.metadata, ValueError('invalid client')])
        self.assertFalse(account.CONFIG.exists())
        self.assertFalse(account.SESSION.exists())
        self.browser.assert_not_called()
        answers = ['1', '2', self.config['issuer'] + '/', self.config['clientId']]
        self.connect(answers, [self.metadata, self.device, self.tokens, {'sub': 'fixture-user'}])
        self.assertEqual(json.loads(account.CONFIG.read_text()), self.config)
        self.assertEqual(account.CONFIG.stat().st_mode & 0o777, 0o600)
        self.assertEqual(account.status(), 'signed in')

    def test_saved_settings_can_be_corrected_before_any_network_call(self):
        account.write_private(account.CONFIG, {'issuer': 'https://old.example', 'clientId': 'bad'})
        request = self.connect(['E', self.config['issuer'], self.config['clientId']],
                               [self.metadata, self.device, self.tokens, {'sub': 'fixture-user'}])
        self.assertEqual(request.call_args_list[0].args[0],
                         self.config['issuer'] + '/.well-known/openid-configuration')
        self.assertEqual(account.configuration(), self.config)
        self.assertEqual(account.status(), 'signed in')

    def test_failed_or_skipped_edit_preserves_existing_settings_and_session(self):
        account.write_private(account.CONFIG, self.config)
        account.write_private(account.SESSION, {'subject': 'original'})
        before = account.CONFIG.read_bytes(), account.SESSION.read_bytes()
        for answers in (['e', ''], ['e', self.config['issuer'], '']):
            self.connect(answers).assert_not_called()
        with self.assertRaises(SystemExit) as cancelled:
            self.connect(['E', 'q'])
        self.assertEqual(cancelled.exception.code, 130)
        for response in ({'error': 'access_denied'}, {'error': 'expired_token'}, KeyboardInterrupt()):
            with self.subTest(response=response), self.assertRaises((ValueError, KeyboardInterrupt)):
                self.connect(['e', self.config['issuer'], 'replacement'],
                             [self.metadata, self.device, response])
        with self.assertRaisesRegex(ValueError, 'identity'):
            self.connect(['e', self.config['issuer'], 'replacement'],
                         [self.metadata, self.device, self.tokens, {}])
        self.assertEqual((account.CONFIG.read_bytes(), account.SESSION.read_bytes()), before)

    def test_enter_uses_saved_settings_and_invalid_json_can_be_replaced(self):
        account.CONFIG.write_text('{broken')
        success = [self.metadata, self.device, self.tokens, {'sub': 'fixture-user'}]
        self.connect(['2', self.config['issuer'], self.config['clientId']], success)
        self.assertEqual(account.configuration(), self.config)
        self.connect(['bad choice', ''], success)
        self.assertEqual(account.status(), 'signed in')

    def test_managed_settings_stay_out_of_manual_edit_flow(self):
        success = [self.metadata, self.device, self.tokens, {'sub': 'fixture-user'}]
        with patch.dict(os.environ, WORKBENCHES_ACCOUNT_ISSUER=self.config['issuer'],
                        WORKBENCHES_ACCOUNT_CLIENT_ID=self.config['clientId']):
            self.connect([], success)
            self.assertFalse(account.CONFIG.exists())
        imported = dict(self.config, organizationId='fixture', credentialBrokerUrl='https://broker.example')
        account.write_private(account.CONFIG, imported)
        self.connect([], success)
        self.assertEqual(json.loads(account.CONFIG.read_text()), imported)

    def test_invalid_session_never_commits_new_settings(self):
        for tokens in (dict(self.tokens, access_token=''), dict(self.tokens, expires_in=0)):
            with self.subTest(tokens=tokens), self.assertRaises(ValueError):
                self.connect(['2', self.config['issuer'], self.config['clientId']],
                             [self.metadata, self.device, tokens, {'sub': 'fixture-user'}])
            self.assertFalse(account.CONFIG.exists())
            self.assertFalse(account.SESSION.exists())

    def test_settings_changed_during_approval_are_not_overwritten(self):
        other = dict(self.config, clientId='other-client')
        with patch.object(account.webbrowser, 'open', side_effect=lambda *_args, **_kwargs:
                          account.write_private(account.CONFIG, other)):
            with self.assertRaisesRegex(ValueError, 'changed during sign-in'):
                self.connect(['2', self.config['issuer'], self.config['clientId']],
                             [self.metadata, self.device, self.tokens, {'sub': 'fixture-user'}])
        self.assertEqual(account.configuration(), other)
        self.assertFalse(account.SESSION.exists())

    def test_session_write_failure_rolls_back_provider(self):
        original = account.write_private

        def fail_session(path, data):
            if path == account.SESSION:
                raise OSError('failed to save session')
            original(path, data)

        for old in (None, dict(self.config, clientId='old')):
            if old:
                original(account.CONFIG, old)
            with self.subTest(old=old), patch.object(account, 'write_private', side_effect=fail_session):
                with self.assertRaisesRegex(OSError, 'failed to save session'):
                    self.connect(['e' if old else '2', self.config['issuer'], self.config['clientId']],
                                 [self.metadata, self.device, self.tokens, {'sub': 'fixture-user'}])
                self.assertEqual(account.configuration(), old)
                self.assertFalse(account.SESSION.exists())

    def test_login_polls_pending_and_slow_down_and_checks_identity(self):
        with patch.object(account, 'request', side_effect=[self.metadata, self.device, {'error': 'authorization_pending'}, {'error': 'slow_down'}, self.tokens, {'sub': 'fixture-user'}]) as request, patch.object(account.time, 'sleep') as sleep:
            self.assertEqual(account.login(self.config), 0)
        self.assertEqual([call.args[0] for call in sleep.call_args_list], [1, 1, 6])
        self.assertEqual(request.call_args.kwargs, {'bearer': 'invalid-fixture-token'})
        session = json.loads(account.SESSION.read_text())
        self.assertEqual(session['subject'], 'fixture-user')
        self.assertEqual(account.SESSION.stat().st_mode & 0o777, 0o600)
        account.write_private(account.CONFIG, self.config)
        self.assertEqual(account.status(), 'signed in')

    def test_only_verified_valid_email_is_retained(self):
        for claims, expected in (
            ({'email': 'work@example.org', 'email_verified': True}, 'work@example.org'),
            ({'email': 'work@example.org', 'email_verified': False}, None),
            ({'email': 'work@example.org', 'email_verified': 'true'}, None),
            ({'email': 'bad\n@example.org', 'email_verified': True}, None),
            ({}, None),
        ):
            with self.subTest(claims=claims), patch.object(account, 'request', side_effect=[
                    self.metadata, self.device, self.tokens, dict(sub='fixture-user', **claims)
            ]) as request, patch.object(account.time, 'sleep'):
                account.login(self.config)
                self.assertIn('email', request.call_args_list[1].args[1]['scope'].split())
                session = json.loads(account.SESSION.read_text())
                self.assertEqual(session.get('email'), expected)
                self.assertEqual(session.get('emailVerified', False), expected is not None)

    def test_issuer_mismatch_or_cross_origin_endpoints_never_get_tokens(self):
        for metadata in (dict(self.metadata, issuer='https://wrong.example'), dict(self.metadata, token_endpoint='https://wrong.example/token')):
            with self.subTest(metadata=metadata), patch.object(account, 'request', return_value=metadata) as request:
                with self.assertRaises(ValueError): account.login(self.config)
                self.assertEqual(request.call_count, 1)
                self.assertFalse(account.SESSION.exists())

    def test_declined_or_expired_approval_never_writes_session(self):
        for error in ('access_denied', 'expired_token'):
            with self.subTest(error=error), patch.object(account, 'request', side_effect=[self.metadata, self.device, {'error': error}]), patch.object(account.time, 'sleep'):
                with self.assertRaises(ValueError): account.login(self.config)
                self.assertFalse(account.SESSION.exists())

    def test_missing_identity_never_reports_signed_in(self):
        with patch.object(account, 'request', side_effect=[self.metadata, self.device, self.tokens, {}]), patch.object(account.time, 'sleep'):
            with self.assertRaises(ValueError): account.login(self.config)
        self.assertFalse(account.SESSION.exists())

    def test_expired_other_client_and_public_sessions_are_not_signed_in(self):
        account.write_private(account.CONFIG, self.config)
        for changes in ({'expiresAt': time.time() - 1}, {'clientId': 'other-client'}, {'issuer': 'https://other.example'}):
            account.write_private(account.SESSION, dict(self.config, subject='fixture-user', expiresAt=time.time() + 60) | changes)
            self.assertEqual(account.status(), 'sign in')
        account.SESSION.chmod(0o644)
        self.assertNotEqual(account.status(), 'signed in')

    def test_browser_opens_complete_verification_url_and_headless_fallback_still_signs_in(self):
        device = dict(self.device, verification_uri_complete='https://identity.example/device?user_code=TEST-CODE')
        with patch.object(account, 'request', side_effect=[self.metadata, device, self.tokens, {'sub': 'fixture-user'}]), patch.object(account.time, 'sleep'):
            self.assertEqual(account.login(self.config), 0)
        self.browser.assert_called_once_with(device['verification_uri_complete'], new=2)
        self.assertEqual(account.SESSION.stat().st_mode & 0o777, 0o600)

    def test_browser_verification_url_cannot_leave_the_configured_origin(self):
        device = dict(self.device, verification_uri_complete='https://other.example/device?user_code=TEST-CODE')
        with patch.object(account, 'request', side_effect=[self.metadata, device]), self.assertRaises(ValueError):
            account.login(self.config)
        self.browser.assert_not_called()
        self.assertFalse(account.SESSION.exists())

    def test_local_logout_removes_only_session_and_is_idempotent(self):
        account.write_private(account.CONFIG, self.config)
        account.write_private(account.SESSION, dict(self.config, subject='fixture-user', expiresAt=time.time() + 60))
        with patch.object(account, 'request', side_effect=AssertionError('unexpected network')):
            self.assertEqual(account.logout(), 0)
            self.assertEqual(account.logout(), 0)
        self.assertFalse(account.SESSION.exists())
        self.assertTrue(account.CONFIG.exists())
        self.assertEqual(account.status(), 'sign in')

    def test_logout_preserves_symlink_and_its_target(self):
        target = self.root / 'important'; target.write_text('preserve')
        account.SESSION.symlink_to(target)
        with self.assertRaises(ValueError): account.logout()
        self.assertTrue(account.SESSION.is_symlink())
        self.assertEqual(target.read_text(), 'preserve')

    def test_https_is_required_and_url_credentials_are_rejected(self):
        for value in ('http://identity.example', 'https://user:password@identity.example', 'https://identity.example/#fragment'):
            with self.subTest(value=value), self.assertRaises(ValueError): account.url(value)

    def test_private_write_preserves_symlink_target(self):
        target = self.root / 'important'; target.write_text('preserve')
        account.SESSION.symlink_to(target)
        with self.assertRaises(ValueError): account.write_private(account.SESSION, {})
        self.assertEqual(target.read_text(), 'preserve')

    def test_background_refresh_token_requires_explicit_offline_consent(self):
        for offline in (False, True):
            tokens = dict(self.tokens, refresh_token='fixture-offline-token')
            env = {'WORKBENCHES_ACCOUNT_OFFLINE': '1'} if offline else {}
            with patch.dict(os.environ, env, clear=True), patch.object(account, 'request', side_effect=[self.metadata, self.device, tokens, {'sub': 'fixture-user'}]) as request, patch.object(account.time, 'sleep'):
                account.login(self.config)
            self.assertEqual('refreshToken' in json.loads(account.SESSION.read_text()), offline)
            self.assertEqual('offline_access' in request.call_args_list[1].args[1]['scope'], offline)

    def test_quit_does_not_write_provider_settings(self):
        for answers in (['Q'], ['1', 'q'], ['2', 'Q'], ['2', self.config['issuer'], 'q']):
            with self.subTest(answers=answers), patch('builtins.input', side_effect=answers):
                with self.assertRaises(SystemExit) as error:
                    account.main()
                self.assertEqual(error.exception.code, 130)
                self.assertFalse(account.CONFIG.exists())
                self.assertFalse(account.SESSION.exists())
                self.browser.assert_not_called()


if __name__ == '__main__':
    unittest.main()
