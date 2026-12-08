from datetime import UTC, datetime

import pytest
from fastapi.testclient import TestClient

from stackapp.main import app, get_store
from stackapp.store import dsn_from_env


class FakeStore:
    def __init__(self, up: bool = True) -> None:
        self.up = up
        self.notes: list[dict] = []

    def ping(self) -> bool:
        return self.up

    def list_notes(self, limit: int) -> list[dict]:
        return list(reversed(self.notes))[:limit]

    def add_note(self, text: str) -> dict:
        note = {
            "id": len(self.notes) + 1,
            "text": text,
            "created_at": datetime.now(UTC).isoformat(),
        }
        self.notes.append(note)
        return note


@pytest.fixture
def store():
    fake = FakeStore()
    app.dependency_overrides[get_store] = lambda: fake
    yield fake
    app.dependency_overrides.clear()


@pytest.fixture
def http(store):
    return TestClient(app)


def test_root_reports_version(http):
    r = http.get("/")
    assert r.status_code == 200
    assert r.json()["service"] == "stackapp"


def test_healthz_does_not_need_database(http, store):
    store.up = False
    assert http.get("/healthz").status_code == 200


def test_readyz_ok_when_database_up(http):
    assert http.get("/readyz").json() == {"status": "ready"}


def test_readyz_503_when_database_down(http, store):
    store.up = False
    assert http.get("/readyz").status_code == 503


def test_add_and_list_notes_newest_first(http):
    assert http.post("/notes", json={"text": "first"}).status_code == 201
    http.post("/notes", json={"text": "second"})
    body = http.get("/notes").json()
    assert [n["text"] for n in body] == ["second", "first"]


def test_list_limit_is_applied(http):
    for i in range(5):
        http.post("/notes", json={"text": f"n{i}"})
    assert len(http.get("/notes?limit=2").json()) == 2


@pytest.mark.parametrize("limit", [0, 101])
def test_list_limit_bounds(http, limit):
    assert http.get(f"/notes?limit={limit}").status_code == 422


@pytest.mark.parametrize("payload", [{}, {"text": ""}, {"text": "x" * 501}])
def test_add_note_validation(http, payload):
    assert http.post("/notes", json=payload).status_code == 422


def test_dsn_reads_password_file(tmp_path, monkeypatch):
    pw = tmp_path / "pw"
    pw.write_text("from-file\n", encoding="utf-8")
    monkeypatch.setenv("POSTGRES_PASSWORD", "from-env")
    monkeypatch.setenv("POSTGRES_PASSWORD_FILE", str(pw))
    monkeypatch.setenv("POSTGRES_HOST", "dbhost")
    dsn = dsn_from_env()
    assert "password=from-file" in dsn
    assert "host=dbhost" in dsn


def test_dsn_falls_back_to_env_password(monkeypatch):
    monkeypatch.delenv("POSTGRES_PASSWORD_FILE", raising=False)
    monkeypatch.setenv("POSTGRES_PASSWORD", "from-env")
    assert "password=from-env" in dsn_from_env()
