"""Offline continuity tests for the 1.7 registry, never an SSH or OIDC client."""
import base64
from pathlib import Path
import struct
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / 'scripts'), str(ROOT / 'credential-broker')]
from core import Broker, BrokerError
from devices import DeviceRegistry

PERSONAL = 'personal'
COMPANY = 'company:fixture'
OWNER = {'iss': 'https://identity.invalid', 'sub': 'example'}


def public_key(number):
    header = struct.pack('>I', 11) + b'ssh-ed25519' + struct.pack('>I', 32)
    return 'ssh-ed25519 ' + base64.b64encode(header + bytes([number]) * 32).decode('ascii')


def device(number, context):
    return dict(context=context, deviceId=f'device-{number:032x}', deviceToken=f'{number:064x}')


class RegistryContinuity(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.config = {
            'database': str(Path(folder.name) / 'test.sqlite'),
            'issuer': OWNER['iss'], 'profiles': {},
            'deviceRegistry': {'enabled': True, 'contexts': {
                PERSONAL: {'enabled': True},
                COMPANY: {'enabled': True, 'members': [
                    {'issuer': OWNER['iss'], 'subject': OWNER['sub']}]}},
            },
        }
        self.reopen()
        self.source, self.destination = self.pair(1, PERSONAL)
        self.office, self.workstation = self.pair(3, COMPANY)

    def reopen(self):
        self.registry = DeviceRegistry(Broker(self.config, None))

    def pair(self, start, context):
        pair = []
        for number in (start, start + 1):
            item = device(number, context)
            info = dict(name=f'fixture-{number}', platform='Linux', username='tester',
                        publicKey=public_key(number), hostKey=public_key(number + 10),
                        address=f'fixture-{number}.invalid')
            self.registry.call(OWNER, 'register', dict(item, metadata=info))
            pair.append(item)
        return pair

    def grant(self, source, destination):
        self.registry.call(OWNER, 'request', dict(source, peerId=destination['deviceId']))
        self.assert_access(destination)
        self.registry.call(OWNER, 'approve', dict(destination, peerId=source['deviceId']))

    def assert_access(self, destination, *sources):
        result = self.registry.call(OWNER, 'sync', destination)
        self.assertEqual([d['id'] for d in result['authorized']],
                         [d['deviceId'] for d in sources])
        return result['expiresAt']

    def test_renewal_after_reload_preserves_only_approved_direction(self):
        self.assert_access(self.source)
        self.assert_access(self.destination)
        self.grant(self.source, self.destination)
        with patch('devices.time.time', return_value=1000):
            expiry = self.assert_access(self.destination, self.source)
        self.assertEqual(expiry, 1600)
        self.reopen()
        with patch('devices.time.time', return_value=1120):
            self.assertEqual(self.assert_access(self.destination, self.source), expiry + 120)
            self.assert_access(self.source)
            self.assert_access(self.workstation)

    def test_revoke_survives_reload_and_preserves_other_context(self):
        self.grant(self.source, self.destination)
        self.grant(self.office, self.workstation)
        self.reopen()
        self.assert_access(self.destination, self.source)
        self.assert_access(self.workstation, self.office)
        self.registry.call(OWNER, 'revoke', dict(self.destination, peerId=self.source['deviceId']))
        self.reopen()
        self.assert_access(self.destination)
        self.assert_access(self.source)
        self.assert_access(self.workstation, self.office)
        self.assert_access(self.office)

    def test_owner_and_context_checks_are_reapplied_on_reload(self):
        self.grant(self.office, self.workstation)
        self.reopen()
        other = dict(OWNER, sub='other')
        for actor, request, error in (
                (other, self.destination, 'device_not_found'),
                (other, self.workstation, 'device_context_denied'),
                (OWNER, dict(self.destination, context=COMPANY), 'device_not_found')):
            with self.subTest(error=error):
                with self.assertRaises(BrokerError) as caught:
                    self.registry.call(actor, 'sync', request)
                self.assertEqual(caught.exception.code, error)
        self.assert_access(self.workstation, self.office)
        self.config['deviceRegistry']['contexts'][COMPANY]['members'] = []
        self.reopen()
        with self.assertRaises(BrokerError) as caught:
            self.registry.call(OWNER, 'sync', self.workstation)
        self.assertEqual(caught.exception.code, 'device_context_denied')
        self.assert_access(self.destination)
