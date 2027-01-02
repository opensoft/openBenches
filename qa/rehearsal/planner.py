"""Read a local candidate as data. No checkout, runner or evidence writer."""
import argparse
import hashlib
import json
import os
import re
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'scripts'))
import release_validation as policy

FILES = ('VERSION', 'config/release-lock.json', 'config/release-tests.json')


def git_bytes(repo, *args):
    env = dict(os.environ, GIT_NO_LAZY_FETCH='1', GIT_NO_REPLACE_OBJECTS='1',
               GIT_ALLOW_PROTOCOL='', GIT_TERMINAL_PROMPT='0')
    return subprocess.run(
        ['git', '-C', str(repo), *args], env=env, check=True,
        capture_output=True, timeout=15).stdout


def candidate_files(repo, commit):
    if not policy.SHA.fullmatch(commit) or git_bytes(
            repo, 'cat-file', '-t', commit).strip() != b'commit':
        raise ValueError('full commit required')
    rows = git_bytes(repo, 'ls-tree', '-l', commit, '--', *FILES)
    blobs = {}
    for row in rows.decode('ascii').splitlines():
        mode, kind, oid, size, path = row.split()
        if mode not in ('100644', '100755') or kind != 'blob' or int(size) > 2**21:
            raise ValueError('invalid candidate file')
        blobs[path] = git_bytes(repo, 'cat-file', 'blob', oid)
    if set(blobs) != set(FILES):
        raise ValueError('incomplete candidate')
    return tuple(blobs[path] for path in FILES)


def suite_summary(name, suite, version):
    cases = policy.cases(suite, version)
    labels = suite.get('labels', [])
    if (not isinstance(labels, list) or not isinstance(cases, list) or not cases
            or not all(isinstance(item, str) and re.fullmatch(r'[a-zA-Z0-9_.-]{1,100}', item)
                       for item in cases + labels)):
        raise ValueError('invalid case or worker identifier')
    return {'suite': name, 'kind': suite['kind'], 'cases': cases, 'labels': labels}


def plan(repo, commit, version):
    raw_version, lock, raw_manifest = candidate_files(repo, commit)
    if raw_version.decode('ascii').strip() != version or json.loads(lock)['version'] != version:
        raise ValueError('candidate version mismatch')
    # The shared validator takes a path, not a dict. Materialize only this blob.
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / 'manifest.json'
        path.write_bytes(raw_manifest)
        manifest = policy.load_manifest(path)
    suites = policy.selected(manifest, version, 'release')
    return {
        'mode': 'offline-plan', 'releaseEligible': False,
        'commit': commit, 'version': version,
        'lockSha256': hashlib.sha256(lock).hexdigest(),
        'manifestSha256': hashlib.sha256(raw_manifest).hexdigest(),
        'maxAgeSeconds': manifest['maxAgeSeconds'],
        'waived': [w['suite'] for w in policy.release_waivers(manifest, version, 'release')],
        'suites': [suite_summary(name, s, version) for name, s in suites.items()],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('repository', type=Path)
    parser.add_argument('commit')
    parser.add_argument('version')
    args = parser.parse_args()
    try:
        result = plan(args.repository, args.commit, args.version)
    except (OSError, subprocess.SubprocessError, ValueError, TypeError, KeyError, AttributeError):
        parser.error('invalid or unavailable local candidate')
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
