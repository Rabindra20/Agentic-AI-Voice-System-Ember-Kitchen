"""
Embedding service — BAAI/bge-small-en-v1.5 self-hosted.
Can run as:
  - Lambda container: CMD ["embedding_handler.handler"]
  - EC2 HTTP service: python embedding_handler.py (FastAPI on :8080)
Model is baked into the Docker image at build time (no runtime download).
"""
import json
import os
import uuid

from sentence_transformers import SentenceTransformer
from qdrant_client import QdrantClient
from qdrant_client.models import Distance, VectorParams, PointStruct

QDRANT_HOST     = os.environ.get("QDRANT_ENDPOINT", "localhost")
COLLECTION_NAME = os.environ.get("QDRANT_COLLECTION", "ember_kitchen_policies")
MODEL_CACHE     = os.environ.get("MODEL_CACHE_DIR", "/opt/model")
VECTOR_DIM      = 384  # bge-small-en-v1.5

_model  = SentenceTransformer("BAAI/bge-small-en-v1.5", cache_folder=MODEL_CACHE)
_qdrant = QdrantClient(url=f"http://{QDRANT_HOST}:6333", timeout=30)


def _ensure_collection():
    existing = [c.name for c in _qdrant.get_collections().collections]
    if COLLECTION_NAME not in existing:
        _qdrant.create_collection(
            collection_name=COLLECTION_NAME,
            vectors_config=VectorParams(size=VECTOR_DIM, distance=Distance.COSINE),
        )


def _index(documents: list[dict]) -> dict:
    _ensure_collection()
    points = [
        PointStruct(
            id=str(uuid.uuid5(uuid.NAMESPACE_DNS, doc["id"])),
            vector=_model.encode(doc["text"]).tolist(),
            payload={"doc_id": doc["id"], "text": doc["text"]},
        )
        for doc in documents
    ]
    _qdrant.upsert(collection_name=COLLECTION_NAME, points=points)
    return {"indexed": len(points)}


def _query(query_text: str, top_k: int = 3) -> dict:
    expanded = f"{query_text} cancel cancellation book reservation modify change dietary allergen allergy"
    _ensure_collection()
    vec = _model.encode(expanded).tolist()
    # qdrant-client >=2.0 uses query_points(); fall back to search() for older versions
    if hasattr(_qdrant, "query_points"):
        response = _qdrant.query_points(collection_name=COLLECTION_NAME, query=vec, limit=top_k)
        hits = response.points
    else:
        hits = _qdrant.search(collection_name=COLLECTION_NAME, query_vector=vec, limit=top_k)
    return {
        "results": [
            {
                "doc_id": r.payload.get("doc_id"),
                "score":  r.score,
                "text":   r.payload.get("text", "")[:500],
            }
            for r in hits
        ]
    }


def _handle(event: dict) -> dict:
    action = event.get("action", "query")
    if action == "index":
        return _index(event.get("documents", []))
    if action == "query":
        return _query(event.get("query", ""), int(event.get("top_k", 3)))
    return {"error": f"Unknown action: {action}"}


# ── Lambda entrypoint ─────────────────────────────────────────────────────────
def handler(event, _context):
    return _handle(event)


# ── HTTP service entrypoint (EC2 mode) ────────────────────────────────────────
if __name__ == "__main__":
    from fastapi import FastAPI
    from pydantic import BaseModel
    import uvicorn

    app = FastAPI(title="Ember Kitchen Embedding Service")

    class EmbedRequest(BaseModel):
        action: str = "query"
        query: str = ""
        top_k: int = 3
        documents: list[dict] = []

    @app.post("/")
    def embed(req: EmbedRequest):
        return _handle(req.dict())

    @app.get("/health")
    def health():
        return {"status": "ok", "collection": COLLECTION_NAME, "qdrant": QDRANT_HOST}

    uvicorn.run(app, host="0.0.0.0", port=8080)
