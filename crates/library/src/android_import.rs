//! A document picked through Android's Storage Access Framework is copied to
//! files/imports/<digest>/<name>. MediaStore can expose the same audio by
//! its original path. Keep the first indexed path so persisted queue entries,
//! playlists and favorites survive a change in import method.
use std::{
    collections::HashMap,
    fs::File,
    io::Read,
    path::{Path, PathBuf},
    time::UNIX_EPOCH,
};

use anyhow::Result;
use rusqlite::{Connection, params};

type Candidates = HashMap<(String, u64), Vec<PathBuf>>;

#[derive(Default)]
pub(super) struct AndroidImports {
    candidates: Option<Candidates>,
}

fn private_copy(path: &Path) -> bool {
    let Some(folder) = path.parent() else {
        return false;
    };
    folder
        .parent()
        .is_some_and(|dir| dir.ends_with("files/imports"))
        && folder
            .file_name()
            .and_then(|s| s.to_str())
            .is_some_and(|s| s.len() == 64 && s.bytes().all(|b| b.is_ascii_hexdigit()))
}

fn same_bytes(mut a: File, mut b: File, mut left: u64) -> bool {
    let mut first = vec![0; 65536];
    let mut second = vec![0; first.len()];
    while left != 0 {
        let n = left.min(first.len() as u64) as usize;
        if a.read_exact(&mut first[..n]).is_err()
            || b.read_exact(&mut second[..n]).is_err()
            || first[..n] != second[..n]
        {
            return false;
        }
        left -= n as u64;
    }
    true
}

impl AndroidImports {
    pub(super) fn is_alias(
        &mut self,
        db: &Connection,
        path: &Path,
        size: u64,
        modified: Option<i64>,
    ) -> Result<bool> {
        let Some(name) = path.file_name().and_then(|n| n.to_str()) else {
            return Ok(false);
        };
        if self.candidates.is_none() {
            let mut files = Candidates::new();
            let mut query = db.prepare("SELECT path, byte_size FROM tracks")?;
            let mut rows = query.query([])?;
            while let Some(row) = rows.next()? {
                let indexed = PathBuf::from(row.get::<_, String>(0)?);
                if let Some(file) = indexed.file_name().and_then(|f| f.to_str()) {
                    files
                        .entry((file.to_owned(), row.get(1)?))
                        .or_default()
                        .push(indexed);
                }
            }
            self.candidates = Some(files);
            db.execute_batch(
                "CREATE TABLE IF NOT EXISTS android_import_pairs(
                alias TEXT PRIMARY KEY, original TEXT NOT NULL, length INTEGER NOT NULL,
                alias_ns INTEGER NOT NULL, original_ns INTEGER NOT NULL) STRICT;
                CREATE TRIGGER IF NOT EXISTS android_drop_pair AFTER DELETE ON tracks BEGIN
                    DELETE FROM android_import_pairs WHERE original = old.path OR alias = old.path;
                END;",
            )?;
        }
        let Some(previous) = self
            .candidates
            .as_ref()
            .and_then(|c| c.get(&(name.to_owned(), size)))
        else {
            return Ok(false);
        };
        let picked = private_copy(path);
        for other in previous {
            // Never collapse intentional identical files in separate user folders.
            if picked == private_copy(other) {
                continue;
            }
            let Ok(indexed) = File::open(other) else {
                continue;
            };
            let Ok(meta) = indexed.metadata() else {
                continue;
            };
            if !meta.is_file() || meta.len() != size {
                continue;
            }
            let stamp = meta
                .modified()
                .ok()
                .and_then(|v| v.duration_since(UNIX_EPOCH).ok())
                .and_then(|d| i64::try_from(d.as_nanos()).ok());
            let pair = params![path.to_str(), other.to_str(), size, modified, stamp];
            if db
                .prepare_cached(
                    "SELECT 1 FROM android_import_pairs WHERE alias=?1 AND original=?2
                AND length=?3 AND alias_ns=?4 AND original_ns=?5",
                )?
                .exists(pair)?
            {
                return Ok(true);
            }
            if File::open(path).is_ok_and(|input| same_bytes(input, indexed, size)) {
                if modified.is_some() && stamp.is_some() {
                    db.prepare_cached(
                        "INSERT OR REPLACE INTO android_import_pairs VALUES(?1,?2,?3,?4,?5)",
                    )?
                    .execute(pair)?;
                }
                return Ok(true);
            }
        }
        Ok(false)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn cross_import_keeps_first_path_and_rechecks_changed_audio() -> Result<()> {
        let dir = tempfile::tempdir()?;
        let picked = dir
            .path()
            .join("files/imports")
            .join("a".repeat(64))
            .join("x.mp3");
        let original = dir.path().join("x.mp3");
        let duplicate = dir.path().join("intentional/x.mp3");
        fs::create_dir_all(picked.parent().unwrap())?;
        fs::create_dir_all(duplicate.parent().unwrap())?;
        for p in [&picked, &original, &duplicate] {
            fs::write(p, b"same")?;
        }
        for (existing, added) in [(&picked, &original), (&original, &picked)] {
            let db = Connection::open_in_memory()?;
            db.execute(
                "CREATE TABLE tracks(path TEXT NOT NULL, byte_size INTEGER)",
                [],
            )?;
            db.execute("INSERT INTO tracks VALUES(?1,4)", [existing.to_str()])?;
            let mut scan = AndroidImports::default();
            assert!(scan.is_alias(&db, added, 4, Some(1))?);
            assert!(scan.is_alias(&db, added, 4, Some(1))?);
            if existing == &original {
                assert!(!scan.is_alias(&db, &duplicate, 4, Some(1))?);
            }
            fs::write(added, b"diff")?;
            assert!(!scan.is_alias(&db, added, 4, Some(2))?);
            fs::write(added, b"same")?;
            db.execute("DELETE FROM tracks", [])?;
            assert!(!AndroidImports::default().is_alias(&db, added, 4, Some(3))?);
            assert!(
                !db.prepare("SELECT 1 FROM android_import_pairs")?
                    .exists([])?
            );
        }
        Ok(())
    }
}
