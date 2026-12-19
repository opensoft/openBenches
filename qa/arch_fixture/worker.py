"""Offline native Arch profiles. No host discovery or hypervisor commands."""
from dataclasses import dataclass
import re
from uuid import uuid4

CASES = ('fresh-install', 'repeat-install', 'shell-install', 'shell-repeat',
         'cancel-preserve', 'cleanup')
LABELS = {'self-hosted', 'Linux', 'workbenches-qa', 'arch'}
DISKS = {'kvm': 'qcow2', 'hyper-v': 'vhdx'}


@dataclass(frozen=True)
class Profile:
    backend: str
    format: str
    guest: str
    capacity_mib: int
    host_reserve_mib: int
    free_gib: int
    isolated: bool
    available: bool


@dataclass(frozen=True)
class Job:
    backend: str
    reset_id: str
    disk: str
    host_key_id: str
    operator_key_id: str
    timeout: int
    golden_sha256: str
    memory_mib: int = 16384
    swap_mib: int = 8192


def check_profile(profile):
    if (profile.backend not in DISKS or profile.format != DISKS[profile.backend]
            or profile.guest != 'arch'):
        raise ValueError('native Arch backend mismatch')
    if profile.available is not True or profile.isolated is not True:
        raise ValueError('busy or unisolated worker')
    limits = (profile.capacity_mib, profile.host_reserve_mib, profile.free_gib)
    if (any(type(value) is not int for value in limits)
            or profile.host_reserve_mib < 2048
            or profile.capacity_mib < Job.memory_mib + profile.host_reserve_mib
            or profile.free_gib < 80):
        raise ValueError('insufficient fixture capacity')


def check_golden(prepared, expected_source, expected_disk, observed_disk):
    # imageSha256 identifies the downloaded image, not its provisioned copy.
    if not all(re.fullmatch('[0-9a-f]{64}', digest)
               for digest in (expected_source, expected_disk)):
        raise ValueError('missing trusted digests')
    if (type(prepared.get('schemaVersion')) is not int or prepared['schemaVersion'] != 1
            or prepared.get('state') != 'prepared-not-registered'
            or prepared.get('cleanup') != 'vm-stopped'
            or prepared.get('registeredRunner') is not False
            or prepared.get('imageSha256') != expected_source
            or observed_disk != expected_disk):
        raise ValueError('untrusted golden disk')


def allocate(profile, manifest, prepared, expected_source, expected_disk, observed_disk):
    check_profile(profile)
    check_golden(prepared, expected_source, expected_disk, observed_disk)
    suite = manifest['suites']['arch-native']
    timeout = suite.get('timeoutSeconds')
    if (suite.get('kind') != 'external' or set(suite.get('labels', [])) != LABELS
            or suite.get('cases') != list(CASES)
            or type(timeout) is not int or timeout <= 0):
        raise ValueError('unexpected Arch suite')
    reset = uuid4().hex
    return Job(profile.backend, reset, f'job-{reset}.{profile.format}',
               uuid4().hex, uuid4().hex, timeout, expected_disk)


@dataclass(frozen=True)
class GuestReport:
    reset_id: str
    disk: str
    host_key_id: str
    operator_key_id: str
    guest: str
    memory_mib: int
    swap_mib: int
    disk_gib: int
    marker: bool
    tools_verified: bool
    private_docker: bool
    restricted_network: bool

    def matches(self, job):
        allocation = (self.reset_id, self.disk, self.host_key_id, self.operator_key_id)
        expected = (job.reset_id, job.disk, job.host_key_id, job.operator_key_id)
        capacity = ((self.memory_mib, job.memory_mib), (self.swap_mib, job.swap_mib),
                    (self.disk_gib, 80))
        checks = (self.marker, self.tools_verified, self.private_docker, self.restricted_network)
        return (allocation == expected and self.guest == 'arch'
                and all(type(value) is int and value >= minimum for value, minimum in capacity)
                and all(flag is True for flag in checks))


@dataclass(frozen=True)
class Inspection:
    reset_id: str
    golden_sha256: str
    stopped: bool
    disk_removed: bool
    keys_removed: bool
    unregistered: bool


def check_deadline(started, now, timeout):
    if not 0 <= now - started < timeout:
        raise TimeoutError


def simulate(job, fixture):
    """Only use a fixture. Never translate result into native runner evidence."""
    completed = []
    started = fixture.clock()
    try:
        fixture.boot_copy(job)
        report = fixture.guest_ready(job)
        if type(report) is not GuestReport or not report.matches(job):
            raise ValueError('guest markers, tools or isolation not verified')
        for case in CASES:
            check_deadline(started, fixture.clock(), job.timeout)
            passed = fixture.perform(job, case)
            check_deadline(started, fixture.clock(), job.timeout)
            if passed is not True:
                outcome = 'case-failed'
                break
            completed.append(case)
        else:
            outcome = 'simulated'
    except TimeoutError:
        outcome = 'timeout'
    except InterruptedError:
        outcome = 'cancelled'
    finally:
        fixture.dispose(job)
        result = fixture.inspect(job)
        if (not isinstance(result, Inspection) or result.reset_id != job.reset_id
                or result.golden_sha256 != job.golden_sha256
                or not all(flag is True for flag in (
                    result.stopped, result.disk_removed, result.keys_removed, result.unregistered))):
            raise ValueError('unverified disposal')
    return {'mode': 'simulation', 'releaseEligible': False, 'outcome': outcome,
            'completed': completed, 'cleanupVerified': True}
