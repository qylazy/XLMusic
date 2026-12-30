use std::{
    borrow::Cow,
    collections::HashMap,
    fs,
    path::{Path, PathBuf},
    time::UNIX_EPOCH,
};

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

fn stamp(metadata: &fs::Metadata) -> Option<i64> {
    metadata
        .modified()
        .ok()
        .and_then(|time| time.duration_since(UNIX_EPOCH).ok())
        .and_then(|elapsed| i64::try_from(elapsed.as_nanos()).ok())
}

fn unchanged(db: &Connection, key: &str, size: u64, modified: Option<i64>) -> Result<bool> {
    Ok(db
        .prepare_cached(
            "SELECT 1 FROM tracks WHERE path = ?1 AND byte_size = ?2 AND modified_ns = ?3
          AND track_number IS NOT NULL",
        )?
        .exists(params![key, size, modified])?)
}

struct Pending {
    path: PathBuf,
    size: u64,
    modified: Option<i64>,
}

fn read_files(pending: &[Pending]) -> Vec<Record> {
    pending
        .iter()
        .filter_map(|file| {
            let path = &file.path;
            let track = read_track(path, path.to_str()?).ok()?;
            Some(Record {
                track,
                byte_size: file.size,
                modified_ns: file.modified,
            })
        })
        .collect()
}

/// The platform returns plain file paths. Avoid a directory walk and multiple
/// realpath/stat round trips through Android's storage layer per song. Resolve
/// each parent once and reject links, directories and missing files.
pub(super) fn files(
    db: &mut Connection,
    paths: &[String],
    mut report: impl FnMut(u32),
) -> Result<u32> {
    #[cfg(target_os = "android")]
    let mut android = super::android_import::AndroidImports::default();
    let mut parents = HashMap::<&Path, PathBuf>::new();
    let mut pending = Vec::with_capacity(BATCH_SIZE);
    let mut count = 0;
    for (index, chunk) in paths.chunks(BATCH_SIZE).enumerate() {
        pending.clear();
        for path in chunk {
            let path = Path::new(path);
            let (Some(parent), Some(name)) = (path.parent(), path.file_name()) else {
                continue;
            };
            if !path.is_absolute() {
                continue;
            }
            let parent = match parents.entry(parent) {
                std::collections::hash_map::Entry::Occupied(entry) => entry.into_mut(),
                std::collections::hash_map::Entry::Vacant(entry) => {
                    let Ok(root) = dunce::canonicalize(parent) else {
                        continue;
                    };
                    entry.insert(root)
                }
            };
            let path = parent.join(name);
            let Ok(meta) = fs::symlink_metadata(&path) else {
                continue;
            };
            if !meta.is_file() {
                continue;
            }
            let Some(key) = path.to_str() else { continue };
            let (size, modified) = (meta.len(), stamp(&meta));
            if unchanged(db, key, size, modified)? {
                continue;
            }
            #[cfg(target_os = "android")]
            if android.is_alias(db, &path, size, modified)? {
                continue;
            }
            pending.push(Pending {
                path,
                size,
                modified,
            });
        }
        // At most two concurrent tag readers. Keep the parser's per-file read
        // limits, skip corrupt entries and preserve input order at commit.
        let mut rows = if pending.len() < 16 {
            read_files(&pending)
        } else {
            let (first, second) = pending.split_at(pending.len() / 2);
            std::thread::scope(|scope| -> Result<_> {
                let worker = std::thread::Builder::new().spawn_scoped(scope, || read_files(second));
                let mut rows = read_files(first);
                match worker {
                    Ok(handle) => rows.extend(
                        handle
                            .join()
                            .map_err(|_| anyhow::anyhow!("Tag reader failed"))?,
                    ),
                    Err(_) => rows.extend(read_files(second)),
                }
                Ok(rows)
            })?
        };
        if paths.len() == 1
            && rows.is_empty()
            && (pending.len() == 1 || !Path::new(&paths[0]).is_file())
        {
            bail!("Cannot import selected audio file");
        }
        count += flush(db, &mut rows)?;
        report(u32::try_from(index * BATCH_SIZE + chunk.len())?);
    }
    Ok(count)
}

pub(super) fn import(db: &mut Connection, paths: Vec<String>) -> Result<u32> {
    #[cfg(target_os = "android")]
    let mut android = super::android_import::AndroidImports::default();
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
            let modified_ns = stamp(&metadata);
            if unchanged(db, key, byte_size, modified_ns)? {
                continue;
            }

            #[cfg(target_os = "android")]
            if android.is_alias(db, path, byte_size, modified_ns)? {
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
        disc_number: None,
        track_number: None,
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
    let number = |get: fn(&Tag) -> Option<u32>| {
        audio
            .primary_tag()
            .into_iter()
            .chain(audio.tags())
            .filter_map(get)
            .find(|value| *value > 0)
    };
    track.disc_number = number(Tag::disk);
    track.track_number = number(Tag::track);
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
        "INSERT INTO tracks(path, title, artist, album, duration_ms, byte_size, modified_ns,
                            search_text, disc_number, track_number)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)
         ON CONFLICT(path) DO UPDATE SET
            title = excluded.title, artist = excluded.artist, album = excluded.album,
            disc_number = excluded.disc_number, track_number = excluded.track_number,
            duration_ms = excluded.duration_ms, byte_size = excluded.byte_size,
            modified_ns = excluded.modified_ns, search_text = excluded.search_text
         WHERE tracks.byte_size <> excluded.byte_size
            OR tracks.modified_ns IS NOT excluded.modified_ns OR tracks.modified_ns IS NULL
            OR tracks.track_number IS NULL",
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
            text,
            t.disc_number.unwrap_or_default(),
            t.track_number.unwrap_or_default()
        ])?;
    }
    drop(insert);
    transaction.commit()?;
    Ok(count.try_into()?)
}
