//! Local, synchronous library API. Run imports on a worker, never the UI thread.
//! The database belongs to this crate. Audio files are only opened for reading.

#[cfg(any(target_os = "windows", target_os = "macos"))]
pub mod acoustic;
pub mod artwork;
pub mod feature_cache;
mod formats;
mod scan;

use std::{fs, path::Path, time::Duration};

use anyhow::{Context, Result, bail, ensure};
use rusqlite::{Connection, params_from_iter};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Track {
    pub path: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    /// Zero when the scanner has no reliable duration.
    pub duration_ms: u64,
}

/// Index individual files and directories recursively. Returns the number of
/// new or changed tracks. Unavailable files remain in the library until removed.
/// A single invalid file returns an error; batch imports skip unreadable entries.
pub fn import_paths(db_path: &str, paths: Vec<String>) -> Result<u32, String> {
    open(db_path)
        .and_then(|mut db| scan::import(&mut db, paths))
        .map_err(|error| format!("{error:#}"))
}

/// Search for literal substrings in title, artist and album, separated by
/// whitespace. Empty queries list the library in a deterministic order.
pub fn search(db_path: &str, query: &str, limit: u32, offset: u32) -> Result<Vec<Track>, String> {
    open(db_path)
        .and_then(|db| find(&db, query, limit, offset))
        .map_err(|error| format!("{error:#}"))
}

/// Remove only the record identified by `Track::path`. The file may be offline.
pub fn remove(db_path: &str, path: &str) -> Result<(), String> {
    open(db_path)
        .and_then(|db| {
            db.execute("DELETE FROM tracks WHERE path = ?1", [path])?;
            Ok(())
        })
        .map_err(|error| format!("{error:#}"))
}

fn open(path: &str) -> Result<Connection> {
    ensure!(!path.is_empty(), "Empty music library database path");
    if let Some(parent) = Path::new(path).parent() {
        fs::create_dir_all(parent).context("Cannot create music library directory")?;
    }
    let db = Connection::open(path).context("Cannot open music library database")?;
    db.busy_timeout(Duration::from_secs(5))?;
    match db.query_row("PRAGMA user_version", [], |row| row.get::<_, u32>(0))? {
        0 => {
            db.pragma_update(None, "journal_mode", "WAL")?;
            db.execute_batch(include_str!("schema.sql"))?;
        }
        1 => {}
        version => bail!("Unsupported music library schema {version}"),
    }
    Ok(db)
}

fn find(db: &Connection, query: &str, limit: u32, offset: u32) -> Result<Vec<Track>> {
    ensure!(!query.contains('\0'), "Invalid search term");
    let mut sql =
        String::from("SELECT path, title, artist, album, duration_ms FROM tracks WHERE 1");
    let mut parameters = Vec::new();
    let mut phrases = Vec::new();

    for (i, term) in query.to_lowercase().split_whitespace().enumerate() {
        ensure!(i < 64, "Too many search terms");
        // A trigram index cannot answer one- or two-character searches (e.g. 周 or 蓝天).
        if term.chars().count() < 3 {
            sql.push_str(" AND instr(search_text, ?) > 0");
            parameters.push(term.to_owned());
        } else {
            phrases.push(format!("\"{}\"", term.replace('"', "\"\"")));
        }
    }

    if !phrases.is_empty() {
        sql.push_str(" AND id IN (SELECT rowid FROM track_fts WHERE track_fts MATCH ?)");
        parameters.push(phrases.join(" AND "));
    }
    sql.push_str(&format!(
        " ORDER BY title COLLATE NOCASE, path LIMIT {limit} OFFSET {offset}"
    ));
    let mut statement = db.prepare(&sql)?;
    let rows = statement.query_map(params_from_iter(parameters), |row| {
        Ok(Track {
            path: row.get(0)?,
            title: row.get(1)?,
            artist: row.get(2)?,
            album: row.get(3)?,
            duration_ms: row.get(4)?,
        })
    })?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}
