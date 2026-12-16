"""Deterministic single-process exercise of a worker's state transitions."""
from dataclasses import dataclass
from hashlib import sha256
import json
import re


@dataclass(frozen=True)
class Pins:
    plan: str
    controller: str
    worker: str
    image: str

    @classmethod
    def bind(cls, plan, controller, worker, image):
        if not all(re.fullmatch('[0-9a-f]{64}', value)
                   for value in (controller, worker, image)):
            raise ValueError('invalid digest')
        payload = json.dumps(plan, sort_keys=True, separators=(',', ':')).encode()
        return cls(sha256(payload).hexdigest(), controller, worker, image)


@dataclass(frozen=True)
class Checkpoint:
    attempt: str
    suite: str
    pins: Pins
    expires: int


class Station:
    """A fixture, not an interprocess lock or a live authorization service."""

    def __init__(self, observed_pins):
        self.observed = observed_pins
        self.used = set()
        self.phase = 'idle'
        self.checkpoint = None

    def reserve(self, plan, pins, attempt, now, *, suitable, consent):
        if type(now) is not int or now < 0:
            raise ValueError('invalid clock')
        if self.phase != 'idle' or not attempt or attempt in self.used:
            raise ValueError('busy or reused attempt')
        actual = Pins.bind(plan, pins.controller, pins.worker, pins.image)
        if suitable is not True or actual != pins or pins != self.observed:
            raise ValueError('unqualified worker or pin mismatch')
        self.pending = [s['suite'] for s in plan['suites'] if s['kind'] == 'external']
        self.consent = frozenset(consent)
        # Only known native suites are unattended. New external suites
        # require an explicit pause by default, even for a simulated run.
        required = set(self.pending) - {'arch-native', 'wsl-native'}
        if not self.pending or not required <= self.consent <= set(self.pending):
            raise ValueError('invalid consent scope')
        self.used.add(attempt)
        self.attempt = attempt
        self.pins = pins
        self.last_time = now
        self.deadline = now + plan['maxAgeSeconds']
        self.phase = 'reserved'

    def _check(self, now):
        if (type(now) is not int or self.observed != self.pins
                or not self.last_time <= now < self.deadline):
            self.abort()
            raise ValueError('expired or mismatched binding')
        self.last_time = now

    def _next(self, now):
        if not self.pending:
            self.phase = 'cleanup'
        elif self.pending[0] in self.consent:
            self.phase = 'needs-operator'
            self.checkpoint = Checkpoint(self.attempt, self.pending[0], self.pins,
                                         min(now + 300, self.deadline))
        else:
            self.phase = 'testing'

    def start(self, now):
        if self.phase != 'reserved':
            raise ValueError('reservation required')
        self._check(now)
        self._next(now)

    def resume(self, checkpoint, now, *, authorized):
        if self.phase != 'needs-operator' or checkpoint != self.checkpoint:
            raise ValueError('unexpected checkpoint')
        self._check(now)
        if authorized is not True or now >= checkpoint.expires:
            self.abort()
            raise ValueError('unapproved or expired consent')
        self.checkpoint = None
        self.phase = 'testing'

    def complete(self, attempt, suite, now):
        if (self.phase != 'testing' or attempt != self.attempt
                or suite != self.pending[0]):
            raise ValueError('unexpected result')
        self._check(now)
        self.pending.pop(0)
        self._next(now)

    def abort(self):
        if self.phase == 'idle':
            raise ValueError('no active job')
        self.checkpoint = None
        self.phase = 'cleanup'

    def verify_cleanup(self, attempt, *, remaining, restored):
        # A separate observer reports the allocation's remaining resources.
        if self.phase != 'cleanup' or attempt != self.attempt:
            raise ValueError('unexpected cleanup receipt')
        if restored is not True or remaining != []:
            raise ValueError('cleanup unverified')
        self.phase = 'idle'
        return {'mode': 'simulation', 'releaseEligible': False,
                'allSuitesSimulated': not self.pending and self.observed == self.pins,
                'cleanupVerified': True}
