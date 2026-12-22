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


def test_server_reply_is_shown_but_never_the_password():
    secret = "s3cret-key-value"
    error = smtplib.SMTPSenderRefused(
        550, f"5.7.1 sender not allowed {secret}".encode(), "a@b.c"
    )
    text = check_smtp.detail(error, secret)
    assert text.startswith("Server said: 550")
    assert "sender not allowed" in text
    assert secret not in text and "***" in text
    assert check_smtp.detail(ValueError("x")) == ""


def test_idle_timeout_is_not_blamed_on_the_sender():
    error = smtplib.SMTPSenderRefused(421, b"4.4.2 Idle timeout, bye bye", "a@b.c")
    text = check_smtp.explain(error)
    assert "idle" in text and "sender" not in text.split("not a problem")[0]
    assert "Run the check again" in text


def test_closing_a_dropped_connection_does_not_crash():
    class Dropped:
        closed = False

        def quit(self):
            raise smtplib.SMTPServerDisconnected("gone")

        def close(self):
            self.closed = True

    server = Dropped()
    check_smtp._close(server)
    assert server.closed
