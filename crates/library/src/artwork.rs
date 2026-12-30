//! Local-only, bounded picture lookup. Never inspect sidecars next to a
//! non-audio file. The UI decodes the selected picture at thumbnail size.
use super::formats;
use lofty::{picture::PictureType, prelude::TaggedFileExt};
use std::{fs, io::Read, path::Path};

const MAX: usize = 4 * 1024 * 1024;

fn image(bytes: &[u8]) -> bool {
    (1..=MAX).contains(&bytes.len())
        && (bytes.starts_with(&[0xff, 0xd8, 0xff])
            || bytes.starts_with(b"\x89PNG\r\n\x1a\n")
            || (bytes.starts_with(b"RIFF") && bytes.get(8..12) == Some(b"WEBP")))
}

pub fn load(path: &Path, artist: bool) -> Option<Vec<u8>> {
    if !path.is_absolute() || !path.symlink_metadata().ok()?.is_file() {
        return None;
    }
    if let formats::Audio::Tagged(audio, _) = formats::read_metadata(path, !artist).ok()?
        && !artist
        && let Some(picture) = audio
            .tags()
            .iter()
            .flat_map(|tag| tag.pictures())
            .filter(|picture| image(picture.data()))
            .min_by_key(|picture| picture.pic_type() != PictureType::CoverFront)
    {
        return Some(picture.data().to_vec());
    }
    let basename = path.file_stem()?.to_str()?;
    let stems: &[&str] = if artist {
        &["artist"]
    } else {
        &[basename, "cover", "folder", "front"]
    };
    for stem in stems {
        for suffix in ["jpg", "jpeg", "png", "webp"] {
            let sidecar = path.with_file_name(format!("{stem}.{suffix}"));
            if sidecar == path
                || !sidecar
                    .symlink_metadata()
                    .is_ok_and(|m| m.is_file() && m.len() <= MAX as u64)
            {
                continue;
            }
            let Ok(file) = fs::File::open(sidecar) else {
                continue;
            };
            let mut bytes = Vec::new();
            if file.take(MAX as u64 + 1).read_to_end(&mut bytes).is_ok() && image(&bytes) {
                return Some(bytes);
            }
        }
    }
    None
}
