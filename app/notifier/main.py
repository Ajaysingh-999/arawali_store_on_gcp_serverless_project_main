"""Sends the order-confirmation email over SMTP (Pub/Sub push subscription).

Works with any SMTP server: Gmail, SendGrid, Mailgun, Brevo, your own server, ...
Outbound port 25 is blocked on Google Cloud: use 587 (STARTTLS) or 465 (SSL).

Config (environment variables):
  SMTP_HOST, SMTP_PORT, SMTP_USERNAME, FROM_EMAIL
  SMTP_PASSWORD  -> injected from Secret Manager
"""
import base64
import json
import os
import smtplib
import ssl
from email.message import EmailMessage
from email.utils import formataddr
from html import escape

import functions_framework

SMTP_HOST = os.environ["SMTP_HOST"]
SMTP_PORT = int(os.environ.get("SMTP_PORT", "587"))
SMTP_USERNAME = os.environ["SMTP_USERNAME"]
SMTP_PASSWORD = os.environ["SMTP_PASSWORD"]
FROM_EMAIL = os.environ["FROM_EMAIL"]
FROM_NAME = os.environ.get("FROM_NAME", "ShopNova")


def build_message(to, d):
    lines = [f"- {i['name']} x{i['qty']}  (${float(i['price']):.2f} each)" for i in d["items"]]
    text = (
        "Thanks for shopping at ShopNova!\n\n"
        "Your order has been received:\n\n"
        + "\n".join(lines)
        + f"\n\nTotal: ${float(d['total']):.2f}\n\nWe will let you know when it ships.\n"
    )
    rows = "".join(
        f"<li>{escape(str(i['name']))} &times; {int(i['qty'])} "
        f"(${float(i['price']):.2f} each)</li>"
        for i in d["items"]
    )
    html = (
        "<p>Thanks for shopping at ShopNova!</p><p>Your order has been received:</p>"
        f"<ul>{rows}</ul><p><b>Total: ${float(d['total']):.2f}</b></p>"
        "<p>We will let you know when it ships.</p>"
    )
    msg = EmailMessage()
    msg["Subject"] = "Your ShopNova order confirmation"
    msg["From"] = formataddr((FROM_NAME, FROM_EMAIL))
    msg["To"] = to
    msg.set_content(text)
    msg.add_alternative(html, subtype="html")
    return msg


def send(msg):
    ctx = ssl.create_default_context()
    if SMTP_PORT == 465:
        server = smtplib.SMTP_SSL(SMTP_HOST, SMTP_PORT, timeout=10, context=ctx)
    else:
        server = smtplib.SMTP(SMTP_HOST, SMTP_PORT, timeout=10)
    with server:
        if SMTP_PORT != 465:
            server.starttls(context=ctx)
        server.login(SMTP_USERNAME, SMTP_PASSWORD)
        server.send_message(msg)


@functions_framework.http
def handler(request):
    envelope = request.get_json(silent=True) or {}
    message = envelope.get("message")
    if not message:
        return "Bad Request: no Pub/Sub message", 400

    d = json.loads(base64.b64decode(message["data"]).decode("utf-8"))
    to = d.get("email")
    if not to:
        print("No email on event, skipping")
        return "", 204

    try:
        send(build_message(to, d))
        print(f"Confirmation sent to {to}")
    except (smtplib.SMTPException, OSError) as e:
        # e.g. bad credentials, recipient rejected, SMTP host unreachable.
        # Log and acknowledge - do not redeliver forever.
        print(f"SMTP send failed for {to}: {type(e).__name__}: {e}")
    return "", 204
