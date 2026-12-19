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
class CleanupRequest:
    attempt: str
    pins: Pins
    challenge: object


@dataclass(frozen=True)
class Observation:
    request: CleanupRequest
    observed_at: int
    stopped: bool
    access_removed: bool
    credentials_removed: bool
    runner_removed: bool
    state_removed: bool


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
        self.cleanup_request = None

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
            if type(now) is int:
                self.last_time = max(self.last_time, now)
            self.abort()
            raise ValueError('expired or mismatched binding')
        self.last_time = now

    def _next(self, now):
        if not self.pending:
            self._request_cleanup()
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

    def poll(self, now, *, controller_alive):
        """Fixture watchdog: an absent operator cannot leave a prompt pending forever."""
        if self.phase in ('idle', 'cleanup'):
            return
        self._check(now)
        if controller_alive is not True or (self.checkpoint and now >= self.checkpoint.expires):
            self.abort()

    def _request_cleanup(self):
        # An opaque local challenge distinguishes stations and pre-cleanup readings.
        self.cleanup_request = CleanupRequest(self.attempt, self.pins, object())
        self.checkpoint = None
        self.phase = 'cleanup'

    def abort(self):
        if self.phase == 'idle':
            raise ValueError('no active job')
        if self.phase != 'cleanup':
            self._request_cleanup()

    def verify_cleanup(self, report, now):
        # Disposal is allowed after the work deadline, but not on stale readback.
        if (self.phase != 'cleanup' or type(now) is not int or now < self.last_time
                or type(report) is not Observation or report.request != self.cleanup_request):
            raise ValueError('unexpected cleanup receipt')
        previous, self.last_time = self.last_time, now
        fresh = (type(report.observed_at) is int and previous <= report.observed_at <= now
                 and now - report.observed_at <= 60)
        flags = (report.stopped, report.access_removed, report.credentials_removed,
                 report.runner_removed, report.state_removed)
        if not fresh or not all(flag is True for flag in flags):
            # Never accept a second answer to a failed inspection challenge.
            self._request_cleanup()
            raise ValueError('cleanup unverified')
        self.cleanup_request = None
        self.phase = 'idle'
        return {'mode': 'simulation', 'releaseEligible': False,
                'allSuitesSimulated': not self.pending and self.observed == self.pins,
                'cleanupVerified': True}
