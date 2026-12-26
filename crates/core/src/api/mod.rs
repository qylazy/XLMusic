//! Only value types cross the bridge. All I/O runs on the FRB worker pool.
pub struct LibraryTrack {
    pub path: String,
    pub title: String,
    pub artist: String,
    pub album: String,
    pub duration_ms: u64,
}

pub fn import_tracks(db_path: String, paths: Vec<String>) -> Result<u32, String> {
    xl_library::import_paths(&db_path, paths)
}

pub fn find_tracks(
    db_path: String,
    query: String,
    limit: u32,
    offset: u32,
) -> Result<Vec<LibraryTrack>, String> {
    Ok(xl_library::search(&db_path, &query, limit, offset)?
        .into_iter()
        .map(|item| LibraryTrack {
            path: item.path,
            title: item.title,
            artist: item.artist,
            album: item.album,
            duration_ms: item.duration_ms,
        })
        .collect())
}

pub fn remove_track(db_path: String, path: String) -> Result<(), String> {
    xl_library::remove(&db_path, &path)
}

/// No raw samples or artwork are written to the feature cache.
pub struct AudioFeatureRow {
    pub path: String,
    pub stamp: String,
    pub data: String,
}

pub fn read_audio_cache(db_path: String) -> Result<Vec<AudioFeatureRow>, String> {
    xl_library::feature_cache::read(db_path.as_ref())
        .map(|rows| {
            rows.into_iter()
                .map(|(path, stamp, data)| AudioFeatureRow { path, stamp, data })
                .collect()
        })
        .map_err(|error| error.to_string())
}

pub fn update_audio_cache(
    db_path: String,
    remove: Vec<String>,
    rows: Vec<AudioFeatureRow>,
) -> Result<(), String> {
    let rows = rows
        .into_iter()
        .map(|row| (row.path, row.stamp, row.data))
        .collect();
    xl_library::feature_cache::update(db_path.as_ref(), remove, rows)
        .map_err(|error| error.to_string())
}

pub fn analyze_local_audio(path: String) -> Option<Vec<f64>> {
    #[cfg(any(target_os = "windows", target_os = "macos"))]
    {
        xl_library::acoustic::analyze(path.as_ref())
    }
    #[cfg(not(any(target_os = "windows", target_os = "macos")))]
    {
        let _ = path;
        None
    }
}

pub fn local_artwork(path: String, artist: bool) -> Option<Vec<u8>> {
    xl_library::artwork::load(path.as_ref(), artist)
}

pub struct ReleaseInfo {
    pub version: String,
    pub notes: String,
    pub url: String,
}

pub fn update_endpoint(repo: String) -> Result<String, String> {
    xl_updater::manifest_url(&repo)
}

pub fn check_release(
    manifest: String,
    public_key: String,
    current: String,
    target: String,
    repo: String,
) -> Result<Option<ReleaseInfo>, String> {
    Ok(
        xl_updater::check(&manifest, &public_key, &current, &target, &repo)?.map(|update| {
            ReleaseInfo {
                version: update.version,
                notes: update.notes,
                url: update.url,
            }
        }),
    )
}
