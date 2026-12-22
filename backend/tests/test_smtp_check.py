"""supabase/check_smtp.py: plain explanations, and the password never leaks."""
import importlib.util
import smtplib
import socket
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "supabase" / "check_smtp.py"
spec = importlib.util.spec_from_file_location("check_smtp", SCRIPT)
check_smtp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check_smtp)


def test_rejected_login_points_at_login_and_smtp_key():
    text = check_smtp.explain(smtplib.SMTPAuthenticationError(535, b"5.7.8 failed"))
    assert "535" in text and "Login" in text and "SMTP key" in text


def test_api_key_instead_of_smtp_key_is_recognised_without_echoing_it():
    secret = "xkeysib-" + "a" * 20
    text = check_smtp.explain(smtplib.SMTPAuthenticationError(535, b"x"), secret)
    assert "API key" in text
    assert secret not in text


def test_sender_recipient_network_and_account_problems():
    assert "sender" in check_smtp.explain(smtplib.SMTPSenderRefused(550, b"x", "a@b.c"))
    assert "recipient" in check_smtp.explain(smtplib.SMTPRecipientsRefused({}))
    assert "Could not reach" in check_smtp.explain(socket.gaierror())
    assert "transactional" in check_smtp.explain(smtplib.SMTPResponseException(554, b"x"))
    assert "port 587" in check_smtp.explain(smtplib.SMTPNotSupportedError("x"))


def test_unknown_errors_name_only_the_type():
    text = check_smtp.explain(ValueError("secret-value"))
    assert "ValueError" in text and "secret-value" not in text
