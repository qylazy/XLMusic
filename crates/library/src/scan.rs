use std::{borrow::Cow, fs, path::Path, time::UNIX_EPOCH};

use anyhow::{Context, Result, bail, ensure};
use lofty::{prelude::*, tag::Tag};
use rusqlite::{Connection, params};
use walkdir::WalkDir;

use super::{Track, formats};

const BATCH_SIZE: usize = 128;
const MAX_TAG_FIELD_BYTES: usize = 16 * 1024;

struct Record {
    track: Track,
    byte_size: u64,
    modified_ns: Option<i64>,
}

pub(super) fn import(db: &mut Connection, paths: Vec<String>) -> Result<u32> {
    let mut batch = Vec::with_capacity(BATCH_SIZE);
    let mut count = 0;
    let single = paths.len() == 1;
    for root in paths {
        let root = match dunce::canonicalize(&root) {
            Ok(path) => path,
            Err(error) if single => {
                return Err(error).with_context(|| format!("Cannot access {root}"));
            }
            Err(_) => continue,
        };
        // Only the explicitly selected root is resolved. Following nested
        // symlinks could unexpectedly index files outside the chosen folder.
        for entry in WalkDir::new(&root) {
            let entry = match entry {
                Ok(entry) if entry.file_type().is_file() => entry,
                Err(error) if single && error.depth() == 0 => return Err(error.into()),
                _ => continue,
            };
            let path = entry.path();
            let strict = single && entry.depth() == 0;
            if entry.depth() > 0 && !formats::is_candidate(path) {
                continue;
            }
            let Ok(metadata) = fs::metadata(path) else {
                if strict {
                    bail!("Cannot stat {}", path.display());
                }
                continue;
            };
            let Some(key) = path.to_str() else { continue };
            let byte_size = metadata.len();
            let modified_ns = metadata
                .modified()
                .ok()
                .and_then(|time| time.duration_since(UNIX_EPOCH).ok())
                .and_then(|elapsed| i64::try_from(elapsed.as_nanos()).ok());

            let unchanged = db
                .prepare_cached(
                    "SELECT 1 FROM tracks WHERE path = ?1 AND byte_size = ?2 AND modified_ns = ?3",
                )?
                .exists(params![key, byte_size, modified_ns])?;
            if unchanged {
                continue;
            }

            let track = match read_track(path, key) {
                Ok(track) => track,
                Err(error) if strict => {
                    return Err(error.context(format!("Cannot read audio file {key}")));
                }
                Err(_) => continue, // A corrupt file must not abort a batch.
            };
            batch.push(Record {
                track,
                byte_size,
                modified_ns,
            });
            if batch.len() == BATCH_SIZE {
                count += flush(db, &mut batch)?;
            }
        }
    }
    Ok(count + flush(db, &mut batch)?)
}

fn read_track(path: &Path, key: &str) -> Result<Track> {
    let mut track = Track {
        path: key.to_owned(),
        title: path
            .file_stem()
            .context("Missing audio file name")?
            .to_string_lossy()
            .into_owned(),
        artist: String::new(),
        album: String::new(),
        duration_ms: 0,
    };
    let (audio, duration_ms) = match formats::read(path)? {
        formats::Audio::Tagged(audio, duration_ms) => (Some(audio), duration_ms),
        formats::Audio::Fallback(duration_ms) => (None, duration_ms),
    };
    ensure!(
        i64::try_from(duration_ms).is_ok(),
        "Audio duration out of range"
    );
    track.duration_ms = duration_ms;
    let Some(audio) = audio else { return Ok(track) };
    let field = |get: fn(&Tag) -> Option<Cow<'_, str>>| {
        audio
            .primary_tag()
            .into_iter()
            .chain(audio.tags())
            .filter_map(get)
            .find(|value| !value.trim().is_empty())
            .map(|value| {
                let value = value.trim();
                value[..value.floor_char_boundary(MAX_TAG_FIELD_BYTES)].to_owned()
            })
    };
    track.title = field(Tag::title).unwrap_or(track.title);
    track.artist = field(Tag::artist).unwrap_or_default();
    track.album = field(Tag::album).unwrap_or_default();
    Ok(track)
}

// Parse metadata without a write lock. Commit bounded batches so readers can
// page through a growing library during a large import.
fn flush(db: &mut Connection, batch: &mut Vec<Record>) -> Result<u32> {
    if batch.is_empty() {
        return Ok(0);
    }
    let transaction = db.transaction()?;
    let mut insert = transaction.prepare_cached(
        "INSERT INTO tracks(path, title, artist, album, duration_ms, byte_size, modified_ns, search_text)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
         ON CONFLICT(path) DO UPDATE SET
            title = excluded.title, artist = excluded.artist, album = excluded.album,
            duration_ms = excluded.duration_ms, byte_size = excluded.byte_size,
            modified_ns = excluded.modified_ns, search_text = excluded.search_text
         WHERE tracks.byte_size <> excluded.byte_size
            OR tracks.modified_ns IS NOT excluded.modified_ns OR tracks.modified_ns IS NULL",
    )?;
    let mut count = 0;
    for record in batch.drain(..) {
        let t = record.track;
        let text = format!("{}\n{}\n{}", t.title, t.artist, t.album).to_lowercase();
        count += insert.execute(params![
            t.path,
            t.title,
            t.artist,
            t.album,
            t.duration_ms,
            record.byte_size,
            record.modified_ns,
            text
        ])?;
    }
    drop(insert);
    transaction.commit()?;
    Ok(count.try_into()?)
}
