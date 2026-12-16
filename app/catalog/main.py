"""Product Catalog function: Firestore lookups, category filter and name search.

GET /api/products            ?category=electronics &q=lamp
GET /api/products/{id}
"""
import json
import os

import functions_framework
from google.cloud import firestore
from google.cloud.firestore_v1.base_query import FieldFilter

_db = None


def products():
    global _db
    if _db is None:
        _db = firestore.Client()
    return _db.collection(os.environ.get("PRODUCTS_COLLECTION", "products"))


def resp(code, body):
    return json.dumps(body), code, {"Content-Type": "application/json"}


@functions_framework.http
def handler(request):
    if request.method != "GET":
        return resp(405, {"message": "Method not allowed"})

    # /api/products or /api/products/<id>
    parts = [p for p in request.path.split("/") if p]
    product_id = parts[2] if len(parts) > 2 else None

    if product_id:
        doc = products().document(product_id).get()
        return resp(200, doc.to_dict()) if doc.exists else resp(404, {"message": "Product not found"})

    category = request.args.get("category")
    q = (request.args.get("q") or "").strip().lower()

    query = products()
    if category:  # indexed equality filter (Firestore single-field index)
        query = query.where(filter=FieldFilter("category", "==", category))
    items = [d.to_dict() for d in query.stream()]
    if q:  # small catalogue: substring match on the name in the function
        items = [i for i in items if q in i.get("name_lower", "")]
    items.sort(key=lambda i: i.get("product_id", ""))

    return resp(200, {"count": len(items), "items": items})
