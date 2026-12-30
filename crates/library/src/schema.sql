BEGIN IMMEDIATE;

CREATE TABLE IF NOT EXISTS tracks (
    id          INTEGER PRIMARY KEY,
    path        TEXT NOT NULL UNIQUE,
    title       TEXT NOT NULL,
    artist      TEXT NOT NULL,
    album       TEXT NOT NULL,
    disc_number INTEGER,
    track_number INTEGER,
    duration_ms INTEGER NOT NULL,
    byte_size   INTEGER NOT NULL,
    modified_ns INTEGER,
    search_text TEXT NOT NULL
) STRICT;
CREATE INDEX IF NOT EXISTS tracks_order ON tracks(title COLLATE NOCASE, path);

CREATE VIRTUAL TABLE IF NOT EXISTS track_fts USING fts5(
    search_text, content='tracks', content_rowid='id', tokenize='trigram'
);
CREATE TRIGGER IF NOT EXISTS tracks_insert AFTER INSERT ON tracks BEGIN
    INSERT INTO track_fts(rowid, search_text) VALUES (new.id, new.search_text);
END;
CREATE TRIGGER IF NOT EXISTS tracks_delete AFTER DELETE ON tracks BEGIN
    INSERT INTO track_fts(track_fts, rowid, search_text)
    VALUES ('delete', old.id, old.search_text);
END;
CREATE TRIGGER IF NOT EXISTS tracks_update AFTER UPDATE OF search_text ON tracks
WHEN old.search_text <> new.search_text BEGIN
    INSERT INTO track_fts(track_fts, rowid, search_text)
    VALUES ('delete', old.id, old.search_text);
    INSERT INTO track_fts(rowid, search_text) VALUES (new.id, new.search_text);
END;

PRAGMA user_version = 1;
COMMIT;
