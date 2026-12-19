//! A catalog call is a pure transformation. The plugin may ask the host for
//! one public JSON document; the host rechecks approval and invokes a fresh
//! worker with the response. An operation never gets a second network step.
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use super::{PluginInfo, call_object, object, objects, parse, policy, present, validate_url};

const MAX_PAGE_BYTES: usize = 128 * 1024;
const MAX_RESPONSE_BYTES: usize = 256 * 1024;
const INVALID_REQUEST: &str = "平台曲库请求参数无效";
const INVALID_PAGE: &str = "平台返回的曲库数据无效";

/// The fields here are the only data that cross into the plugin's JS context.
#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
pub struct CatalogRequest {
    operation: String,
    offset: u32,
    limit: u32,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    playlist_id: Option<String>,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    section: Option<String>,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    query: Option<String>,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    track_id: Option<String>,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    action_id: Option<String>,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    response: Option<String>,
}

fn valid_id(value: &str) -> bool {
    !value.trim().is_empty() && value.len() <= 256 && policy::valid_text(value)
}

impl CatalogRequest {
    fn validate(&self, info: &PluginInfo) -> Result<(), String> {
        let Some(platform) = &info.platform else {
            return Err("此插件没有曲库".into());
        };
        if self.offset > 10_000 || !(1..=50).contains(&self.limit) {
            return Err(INVALID_REQUEST.into());
        }
        // Match the entire shape, not just the operation. For example a search
        // query cannot be supplied alongside a playlist detail request.
        let permission = match (
            self.operation.as_str(),
            self.section.as_deref(),
            self.playlist_id.as_deref(),
            self.query.as_deref(),
            self.track_id.as_deref(),
            self.action_id.as_deref(),
        ) {
            ("playlists", None, None, None, None, None) => "library.playlists",
            ("recommendations", None, None, None, None, None) => "library.recommendations",
            ("daily", None, None, None, None, None) => "library.daily",
            ("favorites", None, None, None, None, None) => "library.favorites",
            ("tracks", Some(section), Some(id), None, None, None) if valid_id(id) => {
                match section {
                    "playlists" => "library.playlists",
                    "recommendations" => "library.recommendations",
                    _ => return Err(INVALID_REQUEST.into()),
                }
            }
            (op @ ("search" | "artists"), None, None, Some(query), None, None)
                if !query.trim().is_empty() && query.len() <= 1024 && policy::valid_text(query) =>
            {
                if op == "search" {
                    "search.tracks"
                } else {
                    "search.artists"
                }
            }
            ("action", None, None, None, Some(track), Some(action))
                if valid_id(track) && platform.actions.iter().any(|entry| entry.id == action) =>
            {
                "track.actions"
            }
            _ => return Err(INVALID_REQUEST.into()),
        };
        if !info.permits(permission) {
            return Err("此平台未声明所需的曲库权限".into());
        }
        if let Some(response) = &self.response
            && (!info.permits("catalog.fetch")
                || response.len() > MAX_RESPONSE_BYTES
                || serde_json::from_str::<Value>(response).is_err())
        {
            return Err("请检查平台联网权限和返回的 JSON 数据".into());
        }
        Ok(())
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Fetch {
    url: String,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Page {
    #[serde(deserialize_with = "objects")]
    items: Vec<Item>,
    #[serde(skip_serializing_if = "Option::is_none")]
    next_offset: Option<u32>,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    personalized: Option<bool>,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Item {
    id: String,
    name: String,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    subtitle: Option<String>,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    album: Option<String>,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    duration_ms: Option<u32>,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    cover_url: Option<String>,
}

fn checked_result(raw: &str, request: &CatalogRequest, info: &PluginInfo) -> Result<Value, String> {
    if let Ok(fetch) = object::<Fetch>(raw) {
        if !info.permits("catalog.fetch") || request.response.is_some() {
            return Err("平台未获准联网或本次请求已使用联网权限".into());
        }
        return Ok(json!({ "url": validate_url(&fetch.url, &info.hosts)? }));
    }
    let mut page: Page = object(raw).map_err(|_| INVALID_PAGE)?;
    if page.items.len() > request.limit as usize
        || page
            .next_offset
            .is_some_and(|next| next <= request.offset || next > 10_000)
    {
        return Err("平台返回的分页数量或下一页位置无效".into());
    }
    for item in &mut page.items {
        if !valid_id(&item.id)
            || item.name.trim().is_empty()
            || [
                Some(&item.name),
                item.subtitle.as_ref(),
                item.album.as_ref(),
            ]
            .into_iter()
            .flatten()
            .any(|text| text.len() > 512 || !policy::valid_text(text))
            || item
                .duration_ms
                .is_some_and(|value| value > i32::MAX as u32)
        {
            return Err(INVALID_PAGE.into());
        }
        if let Some(cover) = &mut item.cover_url {
            if !info.permits("artwork.fetch") || cover.len() > 2048 {
                return Err("平台未声明封面权限或地址过长".into());
            }
            *cover = validate_url(cover, &info.hosts)?;
            if cover.len() > 2048 {
                return Err("平台封面地址过长".into());
            }
        }
    }
    // URL normalization can expand UTF-8 to percent escapes.
    if serde_json::to_vec(&page).map_err(|_| INVALID_PAGE)?.len() > MAX_PAGE_BYTES {
        return Err("平台曲库单页超过 128 KiB".into());
    }
    Ok(json!(page))
}

/// Validate the signed package and permissions on every call, including the
/// network continuation. No JS exceptions or caller data appear in errors.
pub fn catalog(package: &str, request: &CatalogRequest) -> Result<Value, String> {
    let (info, code) = parse(package)?;
    request.validate(&info)?;
    let input = serde_json::to_vec(request).map_err(|_| INVALID_REQUEST)?;
    let json = call_object(&code, input, MAX_PAGE_BYTES, "平台曲库操作失败")?;
    checked_result(&json, request, &info)
}
