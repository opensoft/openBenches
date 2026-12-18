#!/usr/bin/env python3
"""No live identities, provider homes or network required."""
import contextlib
import hashlib
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"
sys.path.insert(0, str(SCRIPTS))
import openprofiler_catalog as catalog


def profile(name="alpha"):
    return {"profile_id": name, "provider": "claude", "account_ref": "account-" + name,
            "name": name, "display_name": name, "aliases": ["alias-" + name],
            "binding_ref": "binding-" + name, "expected_identity": name, "destination": "managed/" + name}


def page(name="alpha", cursor=None):
    return {"company": "example", "revision": "a" * 64,
            "profiles": [profile(name)] if name else [], "next_cursor": cursor}


def accepted():
    return {"company": "example", "revision": "a" * 64, "profiles": [profile()],
            "expires_at": int(time.time()) + 200, "request_id": "11111111-1111-4111-8111-111111111111"}


def preview():
    return dict(accepted(), review_ref="b" * 84)


class HostedTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.helper = self.root / "planner"
        self.helper.write_text(f"#!{sys.executable}\n" + """
import sys,json
line = sys.stdin.readline()
assert "review_ref" not in line and "token" not in line and "canary" not in line
print(json.dumps({"version":1,"changes":[{"profile_id":"alpha","action":"add"}]}),flush=True)
if sys.stdin.readline():
    print(json.dumps({"version":1,"items":[{"profile_id":"alpha","outcome":"credential_pending"}],"interrupted":False}))
""")
        self.helper.chmod(0o700)
        self.token = self.root / "access"
        self.token.write_text("unit.canary.test")
        self.token.chmod(0o600)
        self.config = self.root / "openprofiler.json"
        self.settings = {"company": "example", "service_origin": "https://api.example.invalid",
                         "token_file": str(self.token), "helper": str(self.helper),
                         "helper_sha256": hashlib.sha256(self.helper.read_bytes()).hexdigest()}
        self.save()
        self.config.chmod(0o600)
        self.captured = io.StringIO()
        capture = contextlib.redirect_stdout(self.captured)
        capture.__enter__()
        self.addCleanup(capture.__exit__, None, None, None)

    def tearDown(self):
        self.assertNotIn("canary", self.captured.getvalue())

    def save(self):
        self.config.write_text(json.dumps(self.settings))

    def test_review_and_apply_across_pages(self):
        result = accepted()
        with patch.object(catalog.Connection, "request", side_effect=[
            page(cursor="one"), page("second"), dict(result, review_ref="b"*84), result
        ]) as api:
            self.assertEqual(catalog.onboard(self.config, ["alpha"], ask=lambda _: "y"), 0)
        self.assertIn("cursor=one", api.call_args_list[1].args[0])
        self.assertEqual(api.call_args_list[2].args, ("/preview", {"profile_ids": ["alpha"], "revision": "a"*64}))
        self.assertEqual(api.call_args.args, ("/apply", {"request_id": result["request_id"], "review_ref": "b"*84}))
        self.assertIn("credential_pending", self.captured.getvalue())

    def test_check_cancel_and_empty(self):
        for check in (True, False):
            with patch.object(catalog.Connection, "request", side_effect=[page(), preview()]) as api:
                self.assertEqual(catalog.onboard(self.config, ["alpha"], check, lambda _: "no"), 0)
                self.assertEqual(api.call_count, 2)
        with patch.object(catalog.Connection, "request", return_value=page(None)) as api:
            self.assertEqual(catalog.onboard(self.config), 0)
            api.assert_called_once()

    def test_response_drift_is_terminal(self):
        for responses in [
            [dict(page(), company="other")],
            [page(cursor="one"), page(cursor="one")],
            [page(cursor="one"), dict(page("second"), revision="b"*64)],
            [dict(page(), profiles=[dict(profile(), token="canary")])],
            [page(), dict(preview(), profiles=[profile("second")])],
            [page(), dict(preview(), expires_at=0)],
            [page(), preview(), dict(accepted(), request_id="x"*36)],
            [page(), preview(), catalog.CatalogError("Review changed")],
        ]:
            with patch.object(catalog.Connection, "request", side_effect=responses):
                with self.assertRaises(catalog.CatalogError):
                    catalog.onboard(self.config, ["alpha"], ask=lambda _: "yes")

    def test_refuse_unsafe_configuration_and_unverified_helper(self):
        for origin in ("http://test", "https://user@test", "https://test?bad", "https://test/path"):
            self.settings["service_origin"] = origin
            self.save()
            with self.assertRaises(catalog.CatalogError):
                catalog.Connection(self.config)
        self.settings["service_origin"] = "https://api.example.invalid"
        self.save()
        self.helper.write_text("modified")
        with patch.object(catalog.Connection, "request", side_effect=[page(), preview()]) as api:
            with self.assertRaises(catalog.CatalogError):
                catalog.onboard(self.config, ["alpha"], ask=lambda _: "yes")
            self.assertEqual(api.call_count, 2)
        self.token.chmod(0o644)
        with self.assertRaises(catalog.CatalogError):
            catalog.Connection(self.config).request()

    def test_http_refusal_has_no_redirect_fallback_or_body_disclosure(self):
        for status in (302, 401, 403, 404, 409, 503):
            with patch("http.client.HTTPSConnection") as transport:
                response = transport.return_value.getresponse.return_value
                response.status = status
                with self.assertRaises(catalog.CatalogError) as caught:
                    catalog.onboard(self.config, check=True)
                self.assertNotIn("canary", str(caught.exception))
                response.read.assert_not_called()
                transport.assert_called_once_with("api.example.invalid", 443, timeout=20)
                call = transport.return_value.request.call_args
                self.assertEqual(call.args[:2], ("GET", "/v1/companies/example/profiles?limit=100"))
                self.assertEqual(call.kwargs["headers"]["Authorization"], "Bearer unit.canary.test")

    def test_no_legacy_input_or_output_in_hosted_mode(self):
        result = subprocess.run([sys.executable, str(SCRIPTS / "compose-ai-profiles.py"),
                                 "--openprofiler", str(self.config), "--user", "typed-login",
                                 "--output-dir", str(self.root), "--check"], capture_output=True)
        self.assertEqual(result.returncode, 2)
        self.assertFalse((self.root / "claude-profiles.json").exists())


if __name__ == "__main__":
    unittest.main()
