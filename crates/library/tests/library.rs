use std::{fs, path::Path};

use tempfile::tempdir;
use xl_library::{import_paths, remove, search};

fn path(p: &Path) -> String {
    p.to_str().unwrap().to_owned()
}

// Construct a 500 ms, 8 kHz, 16-bit mono PCM file. No media tools or devices.
fn wav(file: &Path, title: Option<&str>) {
    fn chunk(id: &[u8; 4], payload: &[u8]) -> Vec<u8> {
        let mut bytes = id.to_vec();
        bytes.extend((payload.len() as u32).to_le_bytes());
        bytes.extend(payload);
        if !payload.len().is_multiple_of(2) {
            bytes.push(0);
        }
        bytes
    }
    let mut body = b"WAVE".to_vec();
    body.extend(chunk(
        b"fmt ",
        &[1, 0, 1, 0, 64, 31, 0, 0, 128, 62, 0, 0, 2, 0, 16, 0],
    ));
    if let Some(name) = title {
        let mut info = b"INFO".to_vec();
        info.extend(chunk(b"INAM", format!("{name}\0").as_bytes()));
        info.extend(chunk(b"IART", b"Alpine Duo\0"));
        info.extend(chunk(b"IPRD", b"Sessions\0"));
        body.extend(chunk(b"LIST", &info));
    }
    body.extend(chunk(b"data", &[0; 8_000]));
    fs::write(file, chunk(b"RIFF", &body)).unwrap();
}

#[test]
fn indexes_real_tags_and_searches_literal_substrings() {
    let dir = tempdir().unwrap();
    let db = path(&dir.path().join("nested/index.sqlite"));
    let song = dir.path().join("untitled.WAV");
    wav(&song, Some("雨后的晚霞 100% \"Live\""));
    assert_eq!(import_paths(&db, vec![path(&song)]).unwrap(), 1);
    let tracks = search(&db, "", 10, 0).unwrap();
    assert_eq!(tracks.len(), 1);
    let track = &tracks[0];
    assert_eq!(track.title, "雨后的晚霞 100% \"Live\"");
    assert_eq!(track.artist, "Alpine Duo");
    assert_eq!(track.album, "Sessions");
    assert_eq!(track.duration_ms, 500);
    for term in [
        "后",
        "晚霞",
        "后的晚",
        "PINe 晚霞",
        "Duo sessions",
        "100%",
        "\"Live\"",
    ] {
        assert_eq!(search(&db, term, 10, 0).unwrap(), tracks, "{term}");
    }
    for term in ["_", "*", "OR NOT", "\" OR 1=1 --", "xxx:"] {
        assert!(search(&db, term, 10, 0).unwrap().is_empty(), "{term}");
    }
}

#[test]
fn incrementally_rescans_and_removes_only_the_record() {
    let dir = tempdir().unwrap();
    let db = path(&dir.path().join("index.sqlite"));
    let album = dir.path().join("disc-1");
    fs::create_dir(&album).unwrap();
    let song = album.join("first.wav");
    wav(&song, None);
    fs::write(album.join("cover.jpg"), b"ignore").unwrap();
    fs::write(album.join("broken.wav"), b"bad").unwrap();
    let sources = vec![path(dir.path()), path(&album), path(&song)];
    assert_eq!(import_paths(&db, sources.clone()).unwrap(), 1);
    assert_eq!(import_paths(&db, sources.clone()).unwrap(), 0);
    assert_eq!(search(&db, "first", 5, 0).unwrap()[0].title, "first");

    wav(&song, Some("Second title"));
    assert_eq!(import_paths(&db, sources).unwrap(), 1);
    assert!(search(&db, "first", 5, 0).unwrap().is_empty());
    let record = search(&db, "second", 5, 0).unwrap().pop().unwrap();
    let original = fs::read(&song).unwrap();
    remove(&db, &record.path).unwrap();
    assert_eq!(fs::read(&song).unwrap(), original);
    assert!(search(&db, "second", 5, 0).unwrap().is_empty());
    assert_eq!(import_paths(&db, vec![path(&song)]).unwrap(), 1);
}

#[test]
fn stable_pagination_across_write_batches() {
    let dir = tempdir().unwrap();
    let db = path(&dir.path().join("index.sqlite"));
    for i in 0..135 {
        wav(&dir.path().join(format!("track-{i:03}.wav")), None);
    }
    let files = vec![path(dir.path())];
    assert_eq!(import_paths(&db, files.clone()).unwrap(), 135);
    assert_eq!(import_paths(&db, files).unwrap(), 0);
    assert_eq!(search(&db, "track", 2, 127).unwrap()[1].title, "track-128");
    assert_eq!(search(&db, "", 50, 130).unwrap().len(), 5);
    assert!(search(&db, "", 0, 0).unwrap().is_empty());
}

#[test]
fn explicit_invalid_files_report_errors() {
    let dir = tempdir().unwrap();
    let db = path(&dir.path().join("index.sqlite"));
    let file = dir.path().join("broken.wav");
    assert!(import_paths(&db, vec![path(&file)]).is_err());
    fs::write(&file, b"bad").unwrap();
    assert!(import_paths(&db, vec![path(&file)]).is_err());
    assert!(search(&db, "", 10, 0).unwrap().is_empty());
    let valid = dir.path().join("valid.wav");
    wav(&valid, None);
    let missing = dir.path().join("missing.wav");
    assert_eq!(
        import_paths(&db, vec![path(&valid), path(&file), path(&missing)]).unwrap(),
        1
    );
}

/// Optional format smoke test. FFmpeg only synthesizes disposable inputs here.
#[test]
#[ignore = "requires FFmpeg with MP3 and Opus encoders"]
fn reads_tags_from_multiple_audio_formats() {
    use std::process::Command;

    let dir = tempdir().unwrap();
    let db = path(&dir.path().join("index.sqlite"));
    let codecs = [
        ("libmp3lame", "mp3"),
        ("flac", "flac"),
        ("aac", "m4a"),
        ("alac", "m4a"),
        ("libopus", "opus"),
        ("wavpack", "wv"),
    ];
    for (codec, extension) in codecs {
        let title = format!("音乐试听 {codec}");
        let status = Command::new("ffmpeg")
            .args([
                "-nostdin", "-v", "error", "-f", "lavfi", "-i", "anullsrc", "-t", "1", "-c:a",
                codec,
            ])
            .args([
                "-metadata",
                &format!("title={title}"),
                "-metadata",
                "artist=XL",
                "-metadata",
                "album=Samples",
            ])
            .arg(dir.path().join(format!("{codec}.{extension}")))
            .status()
            .unwrap();
        assert!(status.success(), "Cannot generate {codec}");
    }
    let imported = import_paths(&db, vec![path(dir.path())]).unwrap();
    let tracks = search(&db, "音乐试听", 20, 0).unwrap();
    assert_eq!(imported as usize, codecs.len());
    assert_eq!(tracks.len(), codecs.len(), "{tracks:?}");
    for track in tracks {
        assert_eq!(track.artist, "XL", "{track:?}");
        assert_eq!(track.album, "Samples", "{track:?}");
        assert!((900..=1100).contains(&track.duration_ms), "{track:?}");
    }
}

#[test]
fn probes_bytes_for_direct_imports_and_rejects_truncated_containers() {
    let dir = tempdir().unwrap();
    let db = path(&dir.path().join("index.sqlite"));
    let direct = dir.path().join("extensionless");
    wav(&direct, Some("Content title"));
    assert_eq!(import_paths(&db, vec![path(&direct)]).unwrap(), 1);
    assert_eq!(
        search(&db, "Content title", 1, 0).unwrap()[0].duration_ms,
        500
    );

    let broken = dir.path().join("truncated.wav");
    let bytes = fs::read(&direct).unwrap();
    fs::write(&broken, &bytes[..bytes.len() - 100]).unwrap();
    let error = import_paths(&db, vec![path(&broken)]).unwrap_err();
    assert!(error.contains("Truncated audio data"), "{error}");
    let forged = dir.path().join("oversized.wav");
    let mut bytes = bytes[..64].to_vec();
    bytes[4..8].copy_from_slice(&u32::MAX.to_le_bytes());
    fs::write(&forged, bytes).unwrap();
    assert!(import_paths(&db, vec![path(&forged)]).is_err());
    fs::write(dir.path().join("not-audio.wma"), b"plain text").unwrap();
    fs::write(dir.path().join("not-audio.tak"), b"tBaK").unwrap();
    assert_eq!(import_paths(&db, vec![path(dir.path())]).unwrap(), 0);
    assert_eq!(search(&db, "", 10, 0).unwrap().len(), 1);
}
