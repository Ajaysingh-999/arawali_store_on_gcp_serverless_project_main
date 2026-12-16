"""Order functions (run with VPC access to Cloud SQL). One source, two entry points:

  * process_order  - Pub/Sub push subscription -> writes the order to Cloud SQL (MySQL)
  * get_orders     - GET /api/orders (token-protected) -> the signed-in user's orders

The database is reached through the Cloud SQL Python Connector over private IP.
"""
import base64
import json
import os

import functions_framework
import pymysql
from google.cloud.sql.connector import Connector, IPTypes

from auth import AuthError, authenticate

_connector = None
_conn = None

SCHEMA = """
CREATE TABLE IF NOT EXISTS orders (
  id BIGINT AUTO_INCREMENT PRIMARY KEY,
  message_id VARCHAR(64) NULL,
  user_id VARCHAR(128) NOT NULL,
  total DECIMAL(10,2) NOT NULL,
  status VARCHAR(20) NOT NULL DEFAULT 'PLACED',
  items JSON NOT NULL,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY uq_message (message_id),
  INDEX idx_user (user_id)
)
"""


def get_conn():
    global _connector, _conn
    if _conn is not None:
        try:
            _conn.ping(reconnect=False)
            return _conn
        except Exception:
            _conn = None

    if _connector is None:
        _connector = Connector(ip_type=IPTypes.PRIVATE, refresh_strategy="lazy")
    _conn = _connector.connect(
        os.environ["DB_INSTANCE_CONNECTION_NAME"],
        "pymysql",
        user=os.environ["DB_USER"],
        password=os.environ["DB_PASSWORD"],  # injected from Secret Manager
        db=os.environ["DB_NAME"],
        autocommit=True,
        connect_timeout=10,
        cursorclass=pymysql.cursors.DictCursor,
    )
    with _conn.cursor() as cur:
        cur.execute(SCHEMA)
    return _conn


def resp(code, body):
    return json.dumps(body, default=str), code, {"Content-Type": "application/json"}


@functions_framework.http
def process_order(request):
    """Pub/Sub push endpoint. A non-2xx response makes Pub/Sub retry and finally dead-letter."""
    envelope = request.get_json(silent=True) or {}
    message = envelope.get("message")
    if not message:
        return "Bad Request: no Pub/Sub message", 400

    detail = json.loads(base64.b64decode(message["data"]).decode("utf-8"))
    message_id = message.get("messageId") or message.get("message_id")

    with get_conn().cursor() as cur:
        # INSERT IGNORE + UNIQUE(message_id) makes redelivery of the same message harmless
        cur.execute(
            "INSERT IGNORE INTO orders (message_id, user_id, total, items) VALUES (%s, %s, %s, %s)",
            (message_id, detail["userId"], detail["total"], json.dumps(detail["items"])),
        )
    return "", 204


@functions_framework.http
def get_orders(request):
    try:
        user_id, _ = authenticate(request)
    except AuthError as e:
        return resp(401, {"message": str(e)})
    if request.method != "GET":
        return resp(405, {"message": "Method not allowed"})

    with get_conn().cursor() as cur:
        cur.execute(
            "SELECT id, total, status, items, created_at FROM orders "
            "WHERE user_id=%s ORDER BY id DESC LIMIT 50",
            (user_id,),
        )
        rows = cur.fetchall()
    for r in rows:
        if isinstance(r["items"], (str, bytes)):
            r["items"] = json.loads(r["items"])
    return resp(200, {"user_id": user_id, "orders": rows})
