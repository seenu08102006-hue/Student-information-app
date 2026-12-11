"""Sends plain-text email over SMTP. Never logs message bodies (they hold codes)."""
from __future__ import annotations

import smtplib
import ssl
from email.message import EmailMessage

from ..core import config


class MailError(Exception):
    pass


def send_email(to: str, subject: str, body: str) -> None:
    if not config.EMAIL_ENABLED:
        raise MailError("Email is not configured on this server.")
    msg = EmailMessage()
    msg["From"] = config.SMTP_FROM
    msg["To"] = to
    msg["Subject"] = subject
    msg.set_content(body)
    try:
        if config.SMTP_PORT == 465:
            with smtplib.SMTP_SSL(
                config.SMTP_HOST, config.SMTP_PORT, timeout=15, context=ssl.create_default_context()
            ) as smtp:
                _login_and_send(smtp, msg)
        else:
            with smtplib.SMTP(config.SMTP_HOST, config.SMTP_PORT, timeout=15) as smtp:
                smtp.starttls(context=ssl.create_default_context())
                _login_and_send(smtp, msg)
    except (smtplib.SMTPException, OSError) as exc:
        raise MailError(f"Could not send email: {type(exc).__name__}") from exc


def _login_and_send(smtp: smtplib.SMTP, msg: EmailMessage) -> None:
    if config.SMTP_USER:
        smtp.login(config.SMTP_USER, config.SMTP_PASSWORD)
    smtp.send_message(msg)
