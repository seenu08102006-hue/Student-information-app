"""No network, secrets or live database used by deployment-guard tests."""
import base64
import json
import hashlib
import unittest
from pathlib import Path
from unittest.mock import patch

from ai_staging import BRANCH, CA_FILE, CA_SHA256, POOL, REF, URL, Hold, validate, guard_database


def base_config():
    return {
        "GITHUB_REF": BRANCH,
        "STAGING_ENABLED": "true",
        "STAGING_AI_READY": "true",
        "STAGING_REF": REF,
        "STAGING_URL": URL,
        "PRODUCTION_URL": "https://aaaaaaaaaaaaaaaaaaaa.supabase.co",
        "STAGING_KEY": "sb_publishable_fixture_example_123456789",
        "DATABASE_URL": f"postgresql://postgres.{REF}:synthetic%40password@{POOL}:5432/postgres?sslmode=require",
    }


class PinnedCertificateTests(unittest.TestCase):
    def test_the_supabase_root_certificate_is_the_pinned_one(self):
        data = CA_FILE.read_bytes().replace(b"\r\n", b"\n")
        self.assertTrue(data.startswith(b"-----BEGIN CERTIFICATE-----"))
        self.assertEqual(hashlib.sha256(data).hexdigest(), CA_SHA256)

    def test_a_changed_or_missing_certificate_holds_the_deployment(self):
        with patch("ai_staging.CA_SHA256", "0" * 64):
            with self.assertRaises(Hold):
                validate(base_config())


class ValidateTests(unittest.TestCase):
    def test_valid_staging_tls_and_password_encoding(self):
        params, uid = validate(base_config())
        self.assertIsNone(uid)
        self.assertEqual(params["password"], "synthetic@password")
        self.assertEqual(params["host"], POOL)
        self.assertEqual(params["sslmode"], "verify-full")
        self.assertEqual(Path(params["sslrootcert"]), CA_FILE)

    def test_explicit_test_user(self):
        config = base_config()
        config["STAGING_AI_TEST_USER"] = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
        self.assertEqual(validate(config)[1], config["STAGING_AI_TEST_USER"])

    def test_reject_wrong_project_or_missing_explicit_gate(self):
        cases = [
            ("GITHUB_REF", "refs/heads/main"),
            ("STAGING_ENABLED", ""),
            ("STAGING_AI_READY", ""),
            ("STAGING_REF", "aaaaaaaaaaaaaaaaaaaa"),
            ("STAGING_URL", "https://example.com"),
            ("PRODUCTION_URL", URL),
            ("PRODUCTION_URL", ""),
            ("STAGING_AI_TEST_USER", "not-uuid"),
            ("STAGING_KEY", "sb_secret_privileged_key_123456789"),
            ("STAGING_KEY", ""),
        ]
        for key, value in cases:
            with self.subTest(key=key, value=value), self.assertRaises(Hold):
                validate(base_config() | {key: value})

    def test_reject_overridden_connection_params(self):
        url = base_config()["DATABASE_URL"]
        for bad in [
            url.replace(POOL, "example.com"),
            url.replace(REF, "aaaaaaaaaaaaaaaaaaaa"),
            url.replace(":5432/", ":6543/"),
            url.replace("/postgres?", "/other?"),
            url.replace("sslmode=require", "sslmode=disable"),
            url + "&host=example.com",
            url + "&sslmode=disable",
            url + "#not-allowed",
        ]:
            with self.subTest(url=bad), self.assertRaises(Hold):
                validate(base_config() | {"DATABASE_URL": bad})

    def test_legacy_jwt_must_be_staging_anon(self):
        def jwt(role, ref):
            claims = base64.urlsafe_b64encode(json.dumps({"role": role, "ref": ref}).encode()).decode().rstrip("=")
            return "eyJfixture." + claims + ".signature"
        for role, ref in (("service_role", REF), ("anon", "aaaaaaaaaaaaaaaaaaaa")):
            with self.assertRaises(Hold):
                validate(base_config() | {"STAGING_KEY": jwt(role, ref)})
        validate(base_config() | {"STAGING_KEY": jwt("anon", REF)})


class FakeConnection:
    def __init__(self, result):
        self.result = result
    def execute(self, *_args):
        return self
    def fetchone(self):
        return (self.result,)


class GuardTests(unittest.TestCase):
    def test_requires_phase_one(self):
        with patch("ai_staging.table_exists", return_value=False), self.assertRaisesRegex(Hold, "Phase 1"):
            guard_database(FakeConnection(False), None)

    def test_refuses_checkout_or_subscription_test_mode(self):
        with patch("ai_staging.table_exists", return_value=True):
            for name in ("play_checkout_enabled", "play_test_mode"):
                with patch("ai_staging.setting", side_effect=lambda _, key: (True,) if key == name else None):
                    with self.assertRaisesRegex(Hold, "subscription testing"):
                        guard_database(FakeConnection(False), None)

    def test_refuses_existing_purchase_records(self):
        with patch("ai_staging.table_exists", return_value=True), patch("ai_staging.setting", return_value=(False,)):
            with self.assertRaisesRegex(Hold, "billing records"):
                guard_database(FakeConnection(True), None)

    def test_refuses_live_provider(self):
        settings = {"assistant_v2_enabled": (True,), "assistant_v2_provider": ("openai",)}
        with patch("ai_staging.table_exists", return_value=True), patch("ai_staging.setting", side_effect=lambda _, key: settings.get(key)):
            with self.assertRaisesRegex(Hold, "live assistant"):
                guard_database(FakeConnection(False), None)


if __name__ == "__main__":
    unittest.main()
