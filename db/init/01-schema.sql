-- Runs once, the first time the named volume is empty.
-- To run it again: make down-volumes (destroys data), then make up.

CREATE TABLE IF NOT EXISTS notes (
    id          BIGSERIAL PRIMARY KEY,
    text        TEXT        NOT NULL CHECK (length(text) BETWEEN 1 AND 500),
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO notes (text) VALUES ('stack initialised by db/init/01-schema.sql');
