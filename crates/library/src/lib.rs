//! Local, synchronous library API. Run imports on a worker, never the UI thread.
//! The database belongs to this crate. Audio files are only opened for reading.

#[cfg(any(target_os = "windows", target_os = "macos", target_os = "android"))]
pub mod acoustic;
#[cfg(any(target_os = "android", test))]
mod android_import;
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
    pub disc_number: Option<u32>,
    pub track_number: Option<u32>,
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

/// Android has already enumerated individual files. Report checked rows in
/// bounded batches without opening a database connection per progress update.
pub fn import_files(
    db_path: &str,
    paths: &[String],
    report: impl FnMut(u32),
) -> Result<u32, String> {
    open(db_path)
        .and_then(|mut db| scan::files(&mut db, paths, report))
        .map_err(|error| format!("{error:#}"))
}

/// Search for literal substrings in title, artist and album, separated by
/// whitespace. Empty queries list the library in a deterministic order.
pub fn search(db_path: &str, query: &str, limit: u32, offset: u32) -> Result<Vec<Track>, String> {
    search_ordered(db_path, query, limit, offset, None)
}

/// Apply ordering before pagination so scrolling and play-all see the same
/// sequence, even when the longest song is outside the first title page.
pub fn search_ordered(
    db_path: &str,
    query: &str,
    limit: u32,
    offset: u32,
    order: Option<&str>,
) -> Result<Vec<Track>, String> {
    open(db_path)
        .and_then(|db| find(&db, query, limit, offset, order))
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
    let mut db = Connection::open(path).context("Cannot open music library database")?;
    db.busy_timeout(Duration::from_secs(5))?;
    match db.query_row("PRAGMA user_version", [], |row| row.get::<_, u32>(0))? {
        0 => {
            db.pragma_update(None, "journal_mode", "WAL")?;
            db.execute_batch(include_str!("schema.sql"))?;
        }
        1 => {
            // Additive v1 metadata. Existing clients continue using their
            // named columns. Backfill older rows only on an explicit rescan.
            if !db.column_exists(None, "tracks", "track_number")? {
                let tx = db.transaction_with_behavior(rusqlite::TransactionBehavior::Immediate)?;
                if !tx.column_exists(None, "tracks", "track_number")? {
                    tx.execute_batch(
                        "ALTER TABLE tracks ADD COLUMN disc_number INTEGER;
                         ALTER TABLE tracks ADD COLUMN track_number INTEGER;",
                    )?;
                }
                tx.commit()?;
            }
        }
        version => bail!("Unsupported music library schema {version}"),
    }
    Ok(db)
}

fn find(
    db: &Connection,
    query: &str,
    limit: u32,
    offset: u32,
    order: Option<&str>,
) -> Result<Vec<Track>> {
    ensure!(!query.contains('\0'), "Invalid search term");
    let mut sql = String::from(
        "SELECT path, title, artist, album, duration_ms,
                nullif(disc_number, 0), nullif(track_number, 0) FROM tracks WHERE 1",
    );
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
    let prefix = match order {
        None | Some("defaultOrder" | "title") => "",
        Some("artist") => "artist COLLATE NOCASE, ",
        Some("album") => {
            "album COLLATE NOCASE, artist COLLATE NOCASE,
            coalesce(nullif(disc_number, 0), 1), nullif(track_number, 0) NULLS LAST, "
        }
        Some("duration") => "duration_ms DESC, ",
        Some(_) => bail!("Unsupported music library order"),
    };
    sql.push_str(&format!(
        " ORDER BY {prefix}title COLLATE NOCASE, path LIMIT {limit} OFFSET {offset}"
    ));
    let mut statement = db.prepare(&sql)?;
    let rows = statement.query_map(params_from_iter(parameters), |row| {
        Ok(Track {
            path: row.get(0)?,
            title: row.get(1)?,
            artist: row.get(2)?,
            album: row.get(3)?,
            duration_ms: row.get(4)?,
            disc_number: row.get(5)?,
            track_number: row.get(6)?,
        })
    })?;
    Ok(rows.collect::<rusqlite::Result<_>>()?)
}
