"""Seed the Firestore `products` collection from data/products.json.

Usage:
  GOOGLE_CLOUD_PROJECT=<project-id> python scripts/seed_products.py
(Application Default Credentials are used: `gcloud auth application-default login`
or the credentials exported by google-github-actions/auth.)
"""
import json
import os
from pathlib import Path

from google.cloud import firestore

db = firestore.Client(project=os.environ["GOOGLE_CLOUD_PROJECT"])
collection = db.collection(os.environ.get("PRODUCTS_COLLECTION", "products"))
products = json.loads((Path(__file__).parent.parent / "data" / "products.json").read_text())

batch = db.batch()
for p in products:
    p["name_lower"] = p["name"].lower()
    batch.set(collection.document(p["product_id"]), p)
batch.commit()
print(f"Seeded {len(products)} products")
