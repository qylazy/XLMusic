//! This is the same SQLite file and schema as the original macOS audio index.
//! All operations are short-lived, on the bridge's worker pool. No player
//! instance can keep the file locked while the library is being moved.
use rusqlite::{Connection, Result, params};
use std::{path::Path, time::Duration};

pub type Row = (String, String, String);

fn open(path: &Path) -> Result<Connection> {
    let db = Connection::open(path)?;
    db.busy_timeout(Duration::from_secs(4))?;
    db.execute_batch(
        "CREATE TABLE IF NOT EXISTS features(path TEXT PRIMARY KEY, stamp TEXT, data TEXT);",
    )?;
    Ok(db)
}

pub fn read(path: &Path) -> Result<Vec<Row>> {
    let db = open(path)?;
    let mut statement = db.prepare(
        "SELECT path, stamp, data FROM features WHERE typeof(path)='text'
         AND typeof(stamp)='text' AND typeof(data)='text' AND length(data)<=1024",
    )?;
    statement
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?
        .collect()
}

pub fn update(path: &Path, remove: Vec<String>, upsert: Vec<Row>) -> Result<()> {
    let mut db = open(path)?;
    let tx = db.transaction()?;
    {
        let mut delete = tx.prepare("DELETE FROM features WHERE path=?1")?;
        for entry in remove {
            delete.execute([entry])?;
        }
        let mut save =
            tx.prepare("INSERT OR REPLACE INTO features(path,stamp,data) VALUES(?1,?2,?3)")?;
        for (key, stamp, data) in upsert {
            save.execute(params![key, stamp, data])?;
        }
    }
    tx.commit()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn opens_existing_index_prunes_replaces_and_skips_bad_values() {
        let root = tempfile::tempdir().unwrap();
        let path = root.path().join("本机 音频.sqlite");
        Connection::open(&path)
            .unwrap()
            .execute_batch(
                "CREATE TABLE features(path TEXT PRIMARY KEY, stamp TEXT, data TEXT);
             PRAGMA user_version=1;
             INSERT INTO features VALUES('one','v1','[1]'),('bad',NULL,NULL);",
            )
            .unwrap();
        assert_eq!(
            read(&path).unwrap(),
            vec![("one".into(), "v1".into(), "[1]".into())]
        );
        for v in ["[1]", "[2]"] {
            update(
                &path,
                vec!["one".into()],
                vec![("曲目".into(), "v2".into(), v.into())],
            )
            .unwrap();
        }
        assert_eq!(
            read(&path).unwrap(),
            vec![("曲目".into(), "v2".into(), "[2]".into())]
        );
    }
}
