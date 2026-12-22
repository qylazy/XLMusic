//! Local metadata classification. The host owns consent, optional model calls,
//! user review and playlist creation. No model text or file handles enter JS.
use rquickjs::{Object, Value as JsValue, object::Filter};
use serde::{
    Deserialize, Deserializer, Serialize,
    de::{MapAccess, Visitor, value::MapAccessDeserializer},
};
use serde_json::{Value, json};

use super::{
    extensions::{short_label, valid_local_id},
    parse, policy, present, with_object,
};

const INVALID_MODES: &str = "分类插件的模式或标签声明无效";
const INVALID_REQUEST: &str = "分类模式、曲目或预测标签无效";
const INVALID_RESULT: &str = "分类插件未返回与曲目对应的有效标签";

#[derive(Serialize)]
struct Mode {
    id: String,
    title: String,
    labels: Vec<String>,
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Metadata {
    title: String,
    artist: String,
    album: String,
}

// Serde structs normally accept positional arrays as well. The IPC envelope
// buffers internally tagged variants, so borrowed RawValue is unavailable.
#[derive(Serialize)]
#[serde(transparent)]
struct Track(Metadata);

impl<'de> Deserialize<'de> for Track {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        struct Named;
        impl<'de> Visitor<'de> for Named {
            type Value = Track;

            fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
                f.write_str("a track metadata object")
            }

            fn visit_map<M: MapAccess<'de>>(self, map: M) -> Result<Track, M::Error> {
                Metadata::deserialize(MapAccessDeserializer::new(map)).map(Track)
            }
        }
        deserializer.deserialize_map(Named)
    }
}

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
pub struct ClassifyRequest {
    mode: String,
    tracks: Vec<Track>,
    #[serde(
        default,
        deserialize_with = "present",
        skip_serializing_if = "Option::is_none"
    )]
    predictions: Option<Vec<Option<String>>>,
}

fn classifier_code(package: &str) -> Result<String, String> {
    let (info, code) = parse(package)?;
    if !info.permits("ai.classify") {
        return Err("插件未声明分类权限".into());
    }
    Ok(code)
}

// Do not pass a file path used as a fallback title or a URL as track metadata.
// Ordinary artist and title separators (e.g. AC/DC) remain valid.
fn plain_text(text: &str) -> bool {
    let start = text.trim_start();
    policy::valid_text(text)
        && !text.contains("://")
        && !start.starts_with(['/', '\\'])
        && !["~/", "../", "./", "..\\", ".\\"]
            .iter()
            .any(|prefix| start.starts_with(prefix))
        && !start
            .get(..6)
            .is_some_and(|s| s.eq_ignore_ascii_case("file:/"))
        && !matches!(
            start.as_bytes(),
            [b'A'..=b'Z' | b'a'..=b'z', b':', b'/' | b'\\', ..]
        )
}

// Read the original JS values. JSON.stringify would silently convert holes,
// undefined and non-finite numbers into accepted nulls, and omit extra keys.
pub(super) fn exact_fields(object: &Object, fields: &[&str]) -> bool {
    let mut keys = object.own_keys::<String>(Filter::new().string().symbol());
    (0..fields.len()).all(|_| {
        keys.next()
            .is_some_and(|key| key.is_ok_and(|key| fields.contains(&key.as_str())))
    }) && keys.next().is_none()
}

pub(super) fn items<'js>(
    object: &Object<'js>,
    field: &str,
    min: usize,
    max: usize,
) -> Option<Vec<JsValue<'js>>> {
    let array = object.get::<_, rquickjs::Array>(field).ok()?;
    let length = array
        .as_object()
        .get::<_, JsValue>("length")
        .ok()?
        .as_int()? as usize;
    if !(min..=max).contains(&length) {
        return None;
    }
    // Only dense arrays: never read a missing entry from Array.prototype.
    let keys = array
        .as_object()
        .own_keys::<String>(Filter::new().string().symbol());
    let expected = (0..length)
        .map(|i| i.to_string())
        .chain(["length".to_owned()]);
    if !keys.map(Result::ok).eq(expected.map(Some)) {
        return None;
    }
    (0..length).map(|i| array.get(i).ok()).collect()
}

fn label(value: JsValue) -> Option<String> {
    let text = value.as_string()?.to_string().ok()?;
    (short_label(&text) && plain_text(&text) && !matches!(text.as_str(), "待确认" | "未分类"))
        .then_some(text)
}

fn parse_modes(result: Object) -> Option<Vec<Mode>> {
    if !exact_fields(&result, &["modes"]) {
        return None;
    }
    let mut modes = Vec::<Mode>::new();
    for item in items(&result, "modes", 1, 6)? {
        let object = item.as_object()?;
        if item.is_function()
            || item.is_promise()
            || !exact_fields(object, &["id", "title", "labels"])
        {
            return None;
        }
        let id = object.get::<_, String>("id").ok()?;
        let title = label(object.get("title").ok()?)?;
        if !valid_local_id(&id)
            || modes
                .iter()
                .any(|mode| mode.id == id || mode.title == title)
        {
            return None;
        }
        let mut labels = Vec::new();
        for entry in items(object, "labels", 2, 16)? {
            let entry = label(entry)?;
            if labels.contains(&entry) {
                return None;
            }
            labels.push(entry);
        }
        modes.push(Mode { id, title, labels });
    }
    Some(modes)
}

fn read_modes(code: &str) -> Result<Vec<Mode>, String> {
    with_object(
        code,
        br#"{"operation":"describe"}"#.to_vec(),
        INVALID_MODES,
        |result| parse_modes(result).ok_or_else(|| INVALID_MODES.to_owned()),
    )
}

/// Return only the declared bounded categories, never the package code.
pub fn describe(package: &str) -> Result<Value, String> {
    Ok(json!({"modes": read_modes(&classifier_code(package)?)?}))
}

/// Re-derive the vocabulary from this exact package in a fresh VM, independent
/// of the caller's earlier describe operation. Never accept caller-defined labels.
pub fn classify(package: &str, request: &ClassifyRequest) -> Result<Value, String> {
    let code = classifier_code(package)?;
    let count = request.tracks.len();
    if !(1..=24).contains(&count)
        || !valid_local_id(&request.mode)
        || request.tracks.iter().any(|Track(track)| {
            [&track.title, &track.artist, &track.album]
                .iter()
                .any(|field| field.len() > 256 || !plain_text(field))
        })
    {
        return Err(INVALID_REQUEST.into());
    }
    let mode = read_modes(&code)?
        .into_iter()
        .find(|mode| mode.id == request.mode)
        .ok_or(INVALID_REQUEST)?;
    let valid = |labels: &[Option<String>]| {
        labels.len() == count
            && labels
                .iter()
                .flatten()
                .all(|label| mode.labels.contains(label))
    };
    if request
        .predictions
        .as_ref()
        .is_some_and(|labels| !valid(labels))
    {
        return Err(INVALID_REQUEST.into());
    }
    let mut input = json!(request);
    input["operation"] = json!("classify");
    with_object(
        &code,
        input.to_string().into_bytes(),
        INVALID_RESULT,
        |object| {
            if !exact_fields(&object, &["labels"]) {
                return Err(INVALID_RESULT.into());
            }
            let mut labels = Vec::with_capacity(count);
            for entry in items(&object, "labels", count, count).ok_or(INVALID_RESULT)? {
                labels.push(if entry.is_null() {
                    None
                } else {
                    Some(label(entry).ok_or(INVALID_RESULT)?)
                });
            }
            if !valid(&labels) {
                return Err(INVALID_RESULT.into());
            }
            Ok(json!({"labels": labels}))
        },
    )
}
