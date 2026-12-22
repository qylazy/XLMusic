//! Validate declarative extensions without loading their JavaScript or making requests.
use base64::prelude::*;
use serde::{Deserialize, Serialize};

use super::{Manifest, non_empty_objects, policy, present};

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
pub struct PlatformInfo {
    pub badge: String,
    pub color: String,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    pub icon_png: Option<String>,
    #[serde(
        default,
        deserialize_with = "non_empty_objects",
        skip_serializing_if = "Vec::is_empty"
    )]
    pub actions: Vec<TrackAction>,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct TrackAction {
    pub id: String,
    pub title: String,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct Contribution {
    pub slot: String,
    pub op: String,
    pub id: String,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    pub label: Option<String>,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    pub icon: Option<String>,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    pub command: Option<String>,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    pub position: Option<u8>,
}

const READ: &[&str] = &[
    "library.playlists",
    "library.recommendations",
    "library.favorites",
    "library.daily",
    "search.tracks",
];
const ICONS: &[&str] = &[
    "album", "artist", "music", "heart", "playlist", "history", "search", "queue", "play",
    "shuffle", "star", "clock", "copy", "sparkles", "radio", "next", "folder",
];
const CLASSIFIER: &[&str] = &["library.metadata", "ai.classify", "playlists.create"];
const NETWORK: &[&str] = &["audio.resolve", "catalog.fetch", "artwork.fetch"];

pub(super) fn validate(manifest: &Manifest) -> Result<(), String> {
    let permissions = &manifest.permissions;
    let has = |capability: &str| permissions.iter().any(|value| value == capability);
    if permissions.iter().enumerate().any(|(i, permission)| {
        let value = permission.as_str();
        permissions[..i].contains(permission)
            || !(READ.contains(&value)
                || NETWORK.contains(&value)
                || CLASSIFIER.contains(&value)
                || matches!(
                    value,
                    "search.artists" | "track.actions" | "ui.extend" | "recommend.rank"
                ))
    }) {
        return Err("插件声明了重复或不支持的权限".into());
    }
    let extends_ui = !manifest.contributes.is_empty();
    if has("ui.extend") != extends_ui
        || manifest.contributes.len() > 16
        || manifest.contributes.iter().enumerate().any(|(i, item)| {
            manifest.contributes[..i]
                .iter()
                .any(|other| other.slot == item.slot && other.id == item.id)
                || !item.valid(has)
        })
    {
        return Err("请检查界面扩展的权限、位置、标识和命令".into());
    }

    if has("recommend.rank") {
        if permissions.len() != 2
            || !has("ui.extend")
            || manifest.platform.is_some()
            || manifest.contributes.len() != 1
            || manifest.contributes[0].command.as_deref() != Some("open.sense")
        {
            return Err("推荐插件只能声明独立的推荐入口和离线排序权限".into());
        }
    } else if CLASSIFIER.iter().any(|permission| has(permission)) {
        if permissions.len() != CLASSIFIER.len() + 1
            || !has("ui.extend")
            || !CLASSIFIER.iter().all(|permission| has(permission))
            || manifest.platform.is_some()
            || manifest.contributes.len() != 1
            || manifest.contributes[0].command.as_deref() != Some("open.classifier")
        {
            return Err("分类插件需要独立的分类入口和完整的离线分类权限".into());
        }
    } else if let Some(platform) = &manifest.platform {
        let extends_tracks = !platform.actions.is_empty();
        if !READ.iter().any(|permission| has(permission))
            || (has("search.artists") && !has("search.tracks"))
            || has("track.actions") != extends_tracks
        {
            return Err("请检查平台的曲库、搜索和曲目操作权限".into());
        }
        platform.validate()?;
    } else if permissions != &["ui.extend"] {
        return Err("无平台声明的扩展仅支持界面权限".into());
    }

    if manifest.qualities.is_some() && !has("audio.resolve") {
        return Err("未声明音频解析权限的插件不能设置音质".into());
    }
    if NETWORK.iter().any(|permission| has(permission)) {
        policy::validate_hosts(&manifest.hosts)?;
    } else if !manifest.hosts.is_empty() {
        return Err("离线插件不能声明联网域名".into());
    }
    Ok(())
}

pub(super) fn valid_local_id(id: &str) -> bool {
    (1..=32).contains(&id.len())
        && id.as_bytes()[0].is_ascii_lowercase()
        && id
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || matches!(b, b'_' | b'-'))
}

pub(super) fn short_label(text: &str) -> bool {
    policy::valid_name(text) && text.chars().count() <= 16
}

impl PlatformInfo {
    fn validate(&self) -> Result<(), String> {
        if !(1..=3).contains(&self.badge.len())
            || !self
                .badge
                .bytes()
                .all(|b| b.is_ascii_uppercase() || b.is_ascii_digit())
            || self.color.len() != 7
            || !self.color.starts_with('#')
            || !self.color.bytes().skip(1).all(|b| b.is_ascii_hexdigit())
        {
            return Err("平台标识需使用 1 至 3 位大写字母或数字，以及 #RRGGBB 颜色".into());
        }
        if self
            .icon_png
            .as_deref()
            .is_some_and(|image| !valid_icon(image))
        {
            return Err("平台图标需为 16 至 256 像素的正方形静态 PNG，最大 12 KiB".into());
        }
        if self.actions.len() > 4
            || self.actions.iter().enumerate().any(|(i, action)| {
                !valid_local_id(&action.id)
                    || !short_label(&action.title)
                    || self.actions[..i]
                        .iter()
                        .any(|other| other.id == action.id || other.title == action.title)
            })
        {
            return Err("平台最多声明 4 个标识与名称各不相同的曲目操作".into());
        }
        Ok(())
    }
}

// Screen the PNG envelope and bounds here. The host owns image decoding and
// falls back to the badge on decoder errors.
fn valid_icon(encoded: &str) -> bool {
    if encoded.len() > 16 * 1024 {
        return false;
    }
    let Ok(bytes) = BASE64_STANDARD.decode(encoded) else {
        return false;
    };
    let Some(mut chunks) = bytes.strip_prefix(b"\x89PNG\r\n\x1a\n") else {
        return false;
    };
    let mut header = false;
    let mut pixels = false;
    while let Some((size, rest)) = chunks.split_first_chunk::<4>() {
        let Some((tag, rest)) = rest.split_first_chunk::<4>() else {
            return false;
        };
        let len = u32::from_be_bytes(*size) as usize;
        let Some((data, after)) = rest.split_at_checked(len) else {
            return false;
        };
        let Some((_crc, next)) = after.split_first_chunk::<4>() else {
            return false;
        };
        match tag {
            b"IHDR" if !header && len == 13 => {
                let width = u32::from_be_bytes([data[0], data[1], data[2], data[3]]);
                if !(16..=256).contains(&width) || data[..4] != data[4..8] {
                    return false;
                }
                header = true;
            }
            _ if !header => return false,
            b"IHDR" | b"acTL" | b"fcTL" | b"fdAT" => return false,
            b"IDAT" => pixels |= !data.is_empty(),
            b"IEND" => return pixels && data.is_empty() && next.is_empty(),
            _ => (),
        }
        chunks = next;
    }
    false
}

impl Contribution {
    fn valid(&self, has: impl Fn(&str) -> bool) -> bool {
        let slot = self.slot.as_str();
        let id = self.id.as_str();
        let builtin = match slot {
            "navigation" => matches!(
                id,
                "library" | "favorites" | "playlists" | "history" | "search"
            ),
            "playlistTabs" => matches!(id, "playlists" | "daily" | "recommendations" | "local"),
            "trackMenu" => matches!(id, "playNext" | "addToPlaylist" | "moveUp" | "moveDown"),
            _ => return false,
        };
        if self.position.is_some_and(|position| position > 31)
            || self
                .label
                .as_deref()
                .is_some_and(|label| !short_label(label))
            || self
                .icon
                .as_deref()
                .is_some_and(|icon| !ICONS.contains(&icon))
        {
            return false;
        }
        let changes = self.label.is_some() || self.icon.is_some() || self.position.is_some();
        match (self.op.as_str(), self.command.as_deref()) {
            ("modify", None) => builtin && changes,
            ("remove", None) => builtin && !changes,
            ("add", Some(command))
                if !builtin
                    && valid_local_id(id)
                    && self.label.is_some()
                    && self.icon.is_some() =>
            {
                match (slot, command) {
                    (
                        "navigation",
                        "open.albums" | "open.artists" | "open.queue" | "open.player"
                        | "play.shuffle",
                    ) => true,
                    ("navigation", "open.sense") => has("recommend.rank"),
                    ("navigation", "open.classifier") => has("ai.classify"),
                    ("navigation", "open.platformPlaylists") => has("library.playlists"),
                    ("navigation", "open.platformFavorites") => has("library.favorites"),
                    (
                        "trackMenu",
                        "copy.title" | "copy.artist" | "copy.track" | "search.artist"
                        | "search.title" | "search.album",
                    ) => true,
                    _ => false,
                }
            }
            _ => false,
        }
    }
}
