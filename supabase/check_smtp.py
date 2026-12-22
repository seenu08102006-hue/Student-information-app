"""Check an SMTP login before putting it into Supabase (Authentication -> SMTP).

Supabase's own log only says "535 5.7.8 Authentication failed". This asks the
mail server the same question from your PC and says what to fix. The login
and key are typed here (the key hidden); they are sent only to the mail
server and are never printed, saved or put in a URL.

    python supabase/check_smtp.py

Optionally it also sends one test email, so you can see that it arrives.
"""
from __future__ import annotations

import getpass
import smtplib
import socket
import ssl
import sys
from email.message import EmailMessage

DEFAULT_HOST = "smtp-relay.brevo.com"
DEFAULT_PORT = 587


def explain(error: BaseException, password: str = "") -> str:
    """One plain sentence on what to change. Never includes the password."""
    if isinstance(error, smtplib.SMTPAuthenticationError):
        hint = (
            "The mail server rejected the login (535). In Brevo, open "
            "SMTP & API -> SMTP and copy the exact 'Login' shown there (it is "
            "often NOT your sender email), and use an SMTP key as the password."
        )
        if password.startswith("xkeysib-"):
            hint += (
                " The password you typed looks like an API key (xkeysib-...). "
                "Generate an SMTP key instead (xsmtpsib-...)."
            )
        return hint
    if getattr(error, "smtp_code", None) == 421:
        return (
            "The mail server closed the connection because it sat idle. This is "
            "not a problem with your account or sender. Run the check again."
        )
    if isinstance(error, smtplib.SMTPSenderRefused):
        return (
            "The login works, but the sender address was refused. Add and verify "
            "that sender in Brevo (Senders, domains & dedicated IPs -> Senders)."
        )
    if isinstance(error, smtplib.SMTPRecipientsRefused):
        return "The login works, but the recipient address was refused. Check it."
    if isinstance(error, smtplib.SMTPNotSupportedError):
        return "The server did not offer secure login on this port. Use port 587."
    if isinstance(error, smtplib.SMTPResponseException) and error.smtp_code in (
        530,
        554,
    ):
        return (
            "The server refused to send for this account. In Brevo, check that "
            "transactional email is activated and the account is not suspended."
        )
    if isinstance(error, (socket.timeout, TimeoutError)):
        return "The server did not answer in time. Check your internet connection."
    if isinstance(error, (ConnectionError, socket.gaierror)):
        return "Could not reach the mail server. Check the host and port."
    if isinstance(error, ssl.SSLError):
        return "Secure connection failed. Use port 587 (STARTTLS)."
    return f"Unexpected problem: {type(error).__name__}."


def detail(error: BaseException, password: str = "") -> str:
    """The mail server's own reply (code and text), with the key blanked out."""
    code = getattr(error, "smtp_code", None)
    raw = getattr(error, "smtp_error", b"")
    text = raw.decode("utf-8", "replace") if isinstance(raw, bytes) else str(raw)
    if password:
        text = text.replace(password, "***")
    text = " ".join(text.split())[:300]
    if code is None and not text:
        return ""
    return f"Server said: {code} {text}".strip()


def check_login(host: str, port: int, user: str, password: str) -> smtplib.SMTP:
    server = smtplib.SMTP(host, port, timeout=20)
    server.ehlo()
    server.starttls(context=ssl.create_default_context())
    server.ehlo()
    server.login(user, password)
    return server


def send_test(server: smtplib.SMTP, sender: str, recipient: str) -> None:
    message = EmailMessage()
    message["Subject"] = "StudentSphere SMTP test"
    message["From"] = sender
    message["To"] = recipient
    message.set_content("If you can read this, the SMTP login and sender work.")
    server.send_message(message)


def _close(server: smtplib.SMTP) -> None:
    try:
        server.quit()
    except Exception:  # noqa: BLE001 - the server may already have hung up
        server.close()


def main() -> int:
    print("SMTP login check (nothing typed here is saved or shown again).")
    host = input(f"Host [{DEFAULT_HOST}]: ").strip() or DEFAULT_HOST
    port = int(input(f"Port [{DEFAULT_PORT}]: ").strip() or DEFAULT_PORT)
    user = input("SMTP login (Brevo: SMTP & API -> SMTP -> Login): ").strip()
    password = getpass.getpass("SMTP key (hidden): ").strip()
    if not user or not password:
        print("Both the login and the key are needed.")
        return 2
    # Ask everything first: the mail server hangs up on a connection that
    # sits idle while you type.
    sender = input("Test email: sender address (blank to skip the test email): ").strip()
    recipient = input("Test email: send it to: ").strip() if sender else ""
    print("Connecting...")
    try:
        server = check_login(host, port, user, password)
    except Exception as error:  # noqa: BLE001 - every failure gets an explanation
        print(f"FAILED: {explain(error, password)}")
        if detail(error, password):
            print(detail(error, password))
        return 1
    print("OK: the mail server accepted the login. Use exactly these in Supabase.")
    if not sender or not recipient:
        _close(server)
        return 0
    try:
        send_test(server, sender, recipient)
        print(f"Sent. Look in {recipient}'s inbox and spam folder.")
    except Exception as error:  # noqa: BLE001
        print(f"FAILED to send: {explain(error, password)}")
        if detail(error, password):
            print(detail(error, password))
        return 1
    finally:
        _close(server)
    return 0


if __name__ == "__main__":
    sys.exit(main())
