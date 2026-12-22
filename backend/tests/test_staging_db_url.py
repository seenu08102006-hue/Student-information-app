"""deploy/check_staging_db_url.py: it must agree with the deployment guard."""
import importlib.util
import sys
from pathlib import Path

DEPLOY = Path(__file__).resolve().parents[1] / "deploy"
sys.path.insert(0, str(DEPLOY))
spec = importlib.util.spec_from_file_location("check_staging_db_url", DEPLOY / "check_staging_db_url.py")
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)
import ai_staging  # noqa: E402

GOOD = (
    f"postgresql://postgres.{ai_staging.REF}:Pass1234word"
    f"@{ai_staging.POOL}:5432/postgres?sslmode=require"
)


def guard_accepts(url):
    env = {
        "GITHUB_REF": ai_staging.BRANCH, "STAGING_ENABLED": "true", "STAGING_AI_READY": "true",
        "STAGING_REF": ai_staging.REF, "STAGING_URL": ai_staging.URL,
        "PRODUCTION_URL": "https://abcdefghijklmnopqrst.supabase.co",
        "STAGING_KEY": "sb_publishable_" + "x" * 30, "DATABASE_URL": url,
    }
    try:
        ai_staging.validate(env)
        return True
    except ai_staging.Hold:
        return False
    except ValueError:
        return False


def test_a_correct_address_passes_both():
    assert check.problems(GOOD) == []
    assert guard_accepts(GOOD)


def test_trivial_slips_are_fixed_before_checking():
    slipped = GOOD.replace("postgresql://", "postgres://").split("?")[0] + "  \n"
    assert check.normalize(slipped) == GOOD
    assert check.problems(check.normalize(slipped)) == []


def test_each_wrong_part_is_named_and_the_guard_agrees():
    cases = {
        "6543": GOOD.replace(":5432", ":6543"),
        "server name": GOOD.replace(ai_staging.POOL, "aws-0-ap-south-1.pooler.supabase.com"),
        "user": GOOD.replace(f"postgres.{ai_staging.REF}", "postgres"),
        "path": GOOD.replace("/postgres?", "/other?"),
        "sslmode": GOOD.replace("sslmode=require", "sslmode=disable"),
        "scheme": GOOD.replace("postgresql://", "mysql://"),
    }
    for word, url in cases.items():
        found = check.problems(url)
        assert found, word
        assert not guard_accepts(url), word


def test_password_symbols_must_be_encoded_and_messages_never_echo_it():
    bad = GOOD.replace("Pass1234word", "Pa#ss1234word")
    found = check.problems(bad)
    assert found and not guard_accepts(bad)
    assert all("Pa#ss1234word" not in line and "Pass1234word" not in line for line in found)
    assert check.problems(GOOD.replace("Pass1234word", "Pa%23ss1234word")) == []


def test_connection_failures_get_a_fixed_reason_and_never_echo_the_message():
    secret = "hunter2-private"
    cases = {
        f'FATAL: password authentication failed for user "x" {secret}': "user name or password",
        "FATAL: Tenant or user not found": "project or its region",
        "SSL error: certificate verify failed": "certificate",
        "connection timeout expired": "timed out",
        "could not translate host name": "server name",
        "weird unknown failure": "unclassified",
    }
    for message, word in cases.items():
        reason = ai_staging.classify_db_error(Exception(message))
        assert word in reason, message
        assert secret not in reason
