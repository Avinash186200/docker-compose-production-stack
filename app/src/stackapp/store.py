"""Storage layer. The API depends on the Store protocol, so tests can use a fake."""

from __future__ import annotations

import os
from typing import Protocol

import psycopg
from psycopg.rows import dict_row


class Store(Protocol):
    def ping(self) -> bool: ...
    def list_notes(self, limit: int) -> list[dict]: ...
    def add_note(self, text: str) -> dict: ...


def dsn_from_env() -> str:
    """Build a libpq connection string from POSTGRES_* variables.

    The password is read from POSTGRES_PASSWORD_FILE when set (a Docker secret),
    otherwise from POSTGRES_PASSWORD.
    """
    password = os.environ.get("POSTGRES_PASSWORD", "")
    pw_file = os.environ.get("POSTGRES_PASSWORD_FILE")
    if pw_file:
        with open(pw_file, encoding="utf-8") as fh:
            password = fh.read().strip()
    return psycopg.conninfo.make_conninfo(
        host=os.environ.get("POSTGRES_HOST", "db"),
        port=os.environ.get("POSTGRES_PORT", "5432"),
        dbname=os.environ.get("POSTGRES_DB", "app"),
        user=os.environ.get("POSTGRES_USER", "app"),
        password=password,
        connect_timeout="3",
    )


class PostgresStore:
    """One short-lived connection per call. Simple, and fine at demo scale."""

    def __init__(self, dsn: str) -> None:
        self._dsn = dsn

    def _connect(self) -> psycopg.Connection:
        return psycopg.connect(self._dsn, row_factory=dict_row)

    def ping(self) -> bool:
        try:
            with self._connect() as conn:
                conn.execute("SELECT 1")
            return True
        except psycopg.Error:
            return False

    def list_notes(self, limit: int) -> list[dict]:
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT id, text, created_at FROM notes ORDER BY id DESC LIMIT %s",
                (limit,),
            ).fetchall()
        return [_jsonable(r) for r in rows]

    def add_note(self, text: str) -> dict:
        with self._connect() as conn:
            row = conn.execute(
                "INSERT INTO notes (text) VALUES (%s) RETURNING id, text, created_at",
                (text,),
            ).fetchone()
        return _jsonable(row)


def _jsonable(row: dict) -> dict:
    out = dict(row)
    out["created_at"] = out["created_at"].isoformat()
    return out
