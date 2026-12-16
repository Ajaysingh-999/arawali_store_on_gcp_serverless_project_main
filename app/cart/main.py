"""Shopping Cart function (token-protected): cart CRUD + checkout event to Pub/Sub.

GET  /api/cart
PUT  /api/cart            {"items": [...]}
POST /api/cart/checkout
"""
import json
import os
from datetime import datetime, timedelta, timezone
from decimal import Decimal

import functions_framework
from google.cloud import firestore, pubsub_v1

from auth import AuthError, authenticate

CART_TTL = timedelta(days=7)
_db = None
_publisher = None


def carts():
    global _db
    if _db is None:
        _db = firestore.Client()
    return _db.collection(os.environ.get("CART_COLLECTION", "carts"))


def publisher():
    global _publisher
    if _publisher is None:
        _publisher = pubsub_v1.PublisherClient()
    return _publisher


def resp(code, body):
    return json.dumps(body), code, {"Content-Type": "application/json"}


@functions_framework.http
def handler(request):
    try:
        user_id, email = authenticate(request)
    except AuthError as e:
        return resp(401, {"message": str(e)})

    doc_ref = carts().document(user_id)
    method, path = request.method, request.path

    if method == "GET":
        doc = doc_ref.get()
        return resp(200, {"items": (doc.to_dict() or {}).get("items", []) if doc.exists else []})

    if method == "PUT":
        body = request.get_json(silent=True) or {}
        items = body.get("items", [])
        if not isinstance(items, list):
            return resp(400, {"message": "items must be a list"})
        doc_ref.set({"items": items, "expire_at": datetime.now(timezone.utc) + CART_TTL})
        return resp(200, {"items": items})

    if method == "POST" and path.rstrip("/").endswith("/checkout"):
        doc = doc_ref.get()
        items = (doc.to_dict() or {}).get("items", []) if doc.exists else []
        if not items:
            return resp(400, {"message": "Cart is empty"})
        total = float(sum(Decimal(str(i["price"])) * int(i["qty"]) for i in items))
        event = {"userId": user_id, "email": email, "items": items, "total": total}
        publisher().publish(
            os.environ["CHECKOUT_TOPIC"],
            json.dumps(event).encode("utf-8"),
            source="shop.cart",
            detailType="CheckoutRequested",
        ).result(timeout=10)
        doc_ref.delete()
        return resp(202, {"message": "Order accepted - confirmation email on its way", "total": total})

    return resp(405, {"message": "Method not allowed"})
