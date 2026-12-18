"""
Embedding Lambda — thin proxy to the bge-small-en-v1.5 service running on the Qdrant EC2.
The actual model (BAAI/bge-small-en-v1.5, 384-dim) runs in a Docker container on the EC2
alongside Qdrant, exposed on port 8080. This Lambda just forwards the request.
"""
import json
import os
import urllib.request
import urllib.error

EMBED_SERVICE_URL = os.environ.get("EMBED_SERVICE_URL", "http://localhost:8080")


def handler(event, _context):
    payload = json.dumps(event).encode()
    req = urllib.request.Request(
        EMBED_SERVICE_URL,
        data=payload,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return json.loads(resp.read())
    except urllib.error.URLError as e:
        return {"error": f"Embedding service unreachable: {e}"}
