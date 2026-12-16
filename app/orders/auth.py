"""Verifies the Identity Platform (Firebase-style) ID token sent by the browser.

Replaces the API Gateway + Cognito JWT authorizer of the AWS version:
the token is checked here, inside the function.
"""
import os

from google.auth.transport import requests as g_requests
from google.oauth2 import id_token

PROJECT_ID = os.environ["GCP_PROJECT_ID"]
_request = g_requests.Request()


class AuthError(Exception):
    pass


def authenticate(request):
    """Returns (user_id, email) or raises AuthError."""
    header = request.headers.get("Authorization", "")
    if not header.startswith("Bearer "):
        raise AuthError("Missing bearer token")
    token = header[len("Bearer "):].strip()
    try:
        claims = id_token.verify_firebase_token(token, _request, audience=PROJECT_ID)
    except ValueError as e:
        raise AuthError(f"Invalid token: {e}")
    if not claims:
        raise AuthError("Invalid token")
    if not claims.get("email_verified"):
        raise AuthError("Email address not verified")
    return claims["sub"], claims.get("email")
