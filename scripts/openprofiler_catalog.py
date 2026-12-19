"""Explicit, metadata-only openProfiler company connection for Linux and WSL."""
from __future__ import annotations

import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import time
from urllib.parse import urlencode, urlsplit

from setup_prompts import prompt


class CatalogError(ValueError):
    """Safe message, never raw HTTP, file, or credential data."""


def require(condition, message="Unexpected openProfiler response. Refresh and preview again."):
    if not condition:
        raise CatalogError(message)


def identifier(value):
    return (isinstance(value, str) and value not in (".", "..")
            and re.fullmatch(r"[a-zA-Z0-9_.-]{1,128}", value))


def _unique(pairs):
    require(len(dict(pairs)) == len(pairs))
    return dict(pairs)


def decode(data):
    try:
        return json.loads(data, object_pairs_hook=_unique)
    except (UnicodeError, json.JSONDecodeError, RecursionError):
        raise CatalogError("Invalid openProfiler JSON.") from None


def private(path, limit):
    """Never read a provider home. Only accept the specified user-owned file."""
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as stream:
        info = os.fstat(stream.fileno())
        require(stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid() and not info.st_mode & 0o077,
                "Use a private, user-owned openProfiler connection and token file.")
        data = stream.read(limit + 1)
    require(0 < len(data) <= limit, "Check the openProfiler connection and token file.")
    return data


class Connection:
    def __init__(self, path):
        conf = decode(private(path, 65536))
        require(isinstance(conf, dict) and set(conf) == {
            "company", "service_origin", "token_file", "helper", "helper_sha256"
        } and all(isinstance(x, str) for x in conf.values()), "Invalid openProfiler connection.")
        self.company = conf["company"]
        require(identifier(self.company), "Invalid company identifier.")
        origin = urlsplit(conf["service_origin"])
        require(origin.scheme == "https" and origin.hostname and origin.path in ("", "/")
                and not origin.query and not origin.fragment and origin.username is None
                and origin.password is None and not re.search(r"[\s\\?#]", conf["service_origin"]),
                "Use an administrator-approved HTTPS origin.")
        self.host = origin.hostname
        self.port = origin.port or 443
        self.token = Path(conf["token_file"])
        self.helper = Path(conf["helper"])
        self.digest = conf["helper_sha256"]
        require(self.token.is_absolute() and self.helper.is_absolute()
                and re.fullmatch("[a-f0-9]{64}", self.digest), "Invalid openProfiler paths or helper digest.")

    def request(self, suffix="", body=None):
        # Each request uses a fresh dedicated user token. No redirects or
        # ambient cookies, proxy authentication, or provider credentials.
        token = private(self.token, 16384).strip().decode("ascii")
        require(re.fullmatch(r"[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+", token),
                "Sign in for the dedicated openProfiler catalog audience.")
        client = http.client.HTTPSConnection(self.host, self.port, timeout=20)
        try:
            client.request("GET" if body is None else "POST",
                           f"/v1/companies/{self.company}/profiles{suffix}",
                           body=None if body is None else json.dumps(body).encode(),
                           headers={"Authorization": "Bearer " + token, "Content-Type": "application/json"})
            response = client.getresponse()
            if response.status != 200:
                raise CatalogError({
                    401: "Sign in again for the openProfiler catalog.",
                    403: "Check company membership and the verified GitHub link.",
                    404: "Profile unavailable. Refresh the catalog.",
                    409: "Review changed or expired. Preview again.",
                    503: "Company authority unavailable. Import stopped.",
                }.get(response.status, "Catalog request refused. Check the approved service origin."))
            data = response.read(2_097_153)
            require(len(data) <= 2_097_152)
            return decode(data)
        finally:
            client.close()


def valid_profile(item):
    required = {"profile_id", "provider", "account_ref", "name", "display_name",
                "aliases", "expected_identity", "destination", "binding_ref"}
    require(isinstance(item, dict) and set(item) == required)
    require(all(identifier(item[k]) for k in required - {"aliases", "destination", "display_name"}))
    require(item["provider"] in ("claude", "codex"))
    require(isinstance(item["aliases"], list) and len(item["aliases"]) <= 32
            and all(identifier(name) for name in item["aliases"]))
    label = item["display_name"]
    require(isinstance(label, str) and 0 < len(label) <= 128 and label.isprintable())
    dest = item["destination"]
    require(isinstance(dest, str) and len(dest) <= 240 and dest.startswith("managed/")
            and all(identifier(part) for part in dest.split("/")))


def inventory(conn):
    revision = None
    result, cursors = {}, set()
    query = {"limit": 100}
    while True:
        page = conn.request("?" + urlencode(query))
        require(isinstance(page, dict) and set(page) == {"company", "revision", "profiles", "next_cursor"})
        require(page["company"] == conn.company and isinstance(page["revision"], str)
                and re.fullmatch("[0-9a-f]{64}", page["revision"]))
        revision = revision or page["revision"]
        require(page["revision"] == revision and isinstance(page["profiles"], list)
                and len(page["profiles"]) <= 100)
        for item in page["profiles"]:
            valid_profile(item)
            key = item["profile_id"]
            require(key not in result and len(result) < 8000)
            result[key] = item
        cursor = page["next_cursor"]
        if cursor is None:
            return revision, result
        require(page["profiles"] and isinstance(cursor, str) and 0 < len(cursor) <= 128
                and cursor not in cursors and len(cursors) < 80)
        cursors.add(cursor)
        query["cursor"] = cursor


def planner(conn):
    # Execute the same open descriptor we hashed. Keep unrelated environment
    # secrets and the catalog access token out of the child process.
    keep = {"HOME", "XDG_CONFIG_HOME", "CODEX_PROFILES_HOME", "CHATGPT_PROFILES_HOME",
            "CLAUDE_PROFILES_HOME", "CODEX_PROFILES_MANIFEST", "CLAUDE_PROFILES_MANIFEST",
            "CHATGPT_PROFILES_MANIFEST"}
    with os.fdopen(os.open(conn.helper, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as stream:
        info = os.fstat(stream.fileno())
        require(stat.S_ISREG(info.st_mode) and not info.st_mode & 0o022 and info.st_uid in (0, os.getuid()),
                "Check openProfiler helper ownership and permissions.")
        digest = hashlib.sha256()
        for chunk in iter(lambda: stream.read(131072), b""):
            digest.update(chunk)
        require(digest.hexdigest() == conn.digest, "The openProfiler helper digest does not match.")
        fd = stream.fileno()
        return subprocess.Popen([f"/proc/self/fd/{fd}"], pass_fds=(fd,),
                                env={k: v for k, v in os.environ.items() if k in keep},
                                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)


def exchange(child, selection):
    child.stdin.write(json.dumps(selection, ensure_ascii=False).encode() + b"\n")
    child.stdin.flush()
    raw = child.stdout.readline(131073)
    require(raw.endswith(b"\n") and len(raw) <= 131072,
            "Local state changed or is unsafe. Check paths and preview again.")
    reply = decode(raw)
    require(isinstance(reply, dict) and reply.get("version") == 1)
    return reply


def actions(reply, ids, *, final=False):
    field, kind = ("items", "outcome") if final else ("changes", "action")
    allowed = {"conflict", "unchanged"} | ({"credential_pending"} if final else {"add", "update"})
    items = reply.get(field)
    require(isinstance(items, list) and len(items) <= len(ids))
    for key, item in zip(ids, items):
        require(isinstance(item, dict) and item.get("profile_id") == key and item.get(kind) in allowed)
    if final:
        require(type(reply.get("interrupted")) is bool and reply["interrupted"] == (len(items) != len(ids)))
    else:
        require(len(items) == len(ids))
    return [item[kind] for item in items]


def run(conn, selected, check, ask):
    revision, available = inventory(conn)
    print(f"{conn.company} · {len(available)} authorized profiles")
    for key, item in available.items():
        print(f"{key}  {item['provider']}  {item['display_name']}")
    if not available:
        require(not selected, "No selected profiles are currently authorized.")
        return 0
    if not selected:
        if check:
            return 0
        selected = ask("Profile IDs separated by spaces (empty cancels) ").split()
        if not selected:
            return 0
    require(len(set(selected)) == len(selected) <= 100 and all(k in available for k in selected),
            "Choose up to 100 distinct IDs from the current company.")
    ids = sorted(selected)
    review = conn.request("/preview", {"revision": revision, "profile_ids": ids})
    require(isinstance(review, dict) and set(review) == {
        "company", "revision", "profiles", "expires_at", "review_ref", "request_id"
    })
    reference = review.pop("review_ref")
    require(isinstance(reference, str) and re.fullmatch(r"[a-f0-9]{84,480}", reference))
    require(review["company"] == conn.company and review["revision"] == revision
            and review["profiles"] == [available[k] for k in ids]
            and identifier(review["request_id"]) and len(review["request_id"]) == 36
            and type(review["expires_at"]) is int and time.time() < review["expires_at"] <= time.time() + 300)

    with planner(conn) as child:
        try:
            preview = actions(exchange(child, review), ids)
            for provider in ("claude", "codex"):
                count = sum(available[k]["provider"] == provider for k in ids)
                print(f"{provider} selected {count}")
            for key, action in zip(ids, preview):
                item = available[key]
                names = ", ".join([item["name"], *item["aliases"]])
                print(f"{action}  {key}  {names}  {item['destination']}")
            if check:
                return int("conflict" in preview)
            if all(a == "conflict" for a in preview):
                raise CatalogError("All destinations conflict. Existing profiles preserved.")
            if ask("Apply non-conflicting company metadata only? [y/N] ").strip().lower() not in ("y", "yes"):
                return 0
            require(time.time() < review["expires_at"], "Review expired. Preview again.")
            applied = conn.request("/apply", {"review_ref": reference, "request_id": review["request_id"]})
            require(applied == review and time.time() < review["expires_at"])
            outcomes = actions(exchange(child, applied), ids, final=True)
            for key, outcome in zip(ids, outcomes):
                print(f"{key}  {outcome}")
            print("Metadata only. Credential readiness and launch permission require separate checks.")
            require(len(outcomes) == len(ids), "Import interrupted. Preview again to resume.")
            return int("conflict" in outcomes)
        finally:
            child.stdin.close()


def onboard(path, selected=(), check=False, ask=prompt):
    try:
        return run(Connection(path), selected, check, ask)
    except CatalogError:
        raise
    except (ValueError, OSError, KeyError, TypeError, http.client.HTTPException, subprocess.SubprocessError):
        raise CatalogError("Company import stopped. Check the connection and preview again.") from None
