"""HTTP API: liveness, readiness and a tiny notes resource."""

from __future__ import annotations

from functools import lru_cache
from typing import Annotated

from fastapi import Depends, FastAPI, HTTPException, Query
from pydantic import BaseModel, Field

from . import __version__
from .store import PostgresStore, Store, dsn_from_env

app = FastAPI(title="stackapp", version=__version__)


@lru_cache(maxsize=1)
def get_store() -> Store:
    return PostgresStore(dsn_from_env())


StoreDep = Annotated[Store, Depends(get_store)]


class NoteIn(BaseModel):
    text: str = Field(min_length=1, max_length=500)


@app.get("/")
def root() -> dict:
    return {"service": "stackapp", "version": __version__}


@app.get("/healthz")
def healthz() -> dict:
    """Liveness: the process is up. Does not touch the database."""
    return {"status": "ok"}


@app.get("/readyz")
def readyz(store: StoreDep) -> dict:
    """Readiness: the database answers. Returns 503 if it does not."""
    if not store.ping():
        raise HTTPException(status_code=503, detail="database unavailable")
    return {"status": "ready"}


@app.get("/notes")
def list_notes(store: StoreDep, limit: Annotated[int, Query(ge=1, le=100)] = 20) -> list[dict]:
    return store.list_notes(limit)


@app.post("/notes", status_code=201)
def add_note(note: NoteIn, store: StoreDep) -> dict:
    return store.add_note(note.text)
