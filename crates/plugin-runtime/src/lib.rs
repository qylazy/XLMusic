//! XLMusic audio sources and platform extensions. The host owns user consent, process
//! isolation, the network client and playback. This crate does no I/O.
#![forbid(unsafe_code)]

use std::time::{Duration, Instant};

use rquickjs::{Context, Ctx, Function, Object, Runtime, context::intrinsic};
use serde::{Deserialize, Deserializer, Serialize, de::DeserializeOwned};
use serde_json::value::RawValue;

mod catalog;
mod classifier;
mod recommend;
pub use recommend::{Candidate, rank};
mod extensions;
mod policy;
mod signature;
pub use catalog::{CatalogRequest, catalog};
pub use classifier::{ClassifyRequest, classify, describe};
pub use extensions::{Contribution, PlatformInfo, TrackAction};
pub use policy::validate_url;

pub const MAX_PACKAGE_BYTES: usize = 256 * 1024;
const HEAP_BYTES: usize = 8 * 1024 * 1024;
const STACK_BYTES: usize = 256 * 1024;
const TIME_LIMIT: Duration = Duration::from_millis(150);

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct PluginInfo {
    pub id: String,
    pub name: String,
    pub version: String,
    pub hosts: Vec<String>,
    pub permissions: Vec<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub qualities: Option<Vec<String>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub publisher_key: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub platform: Option<PlatformInfo>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub contributes: Vec<Contribution>,
}

impl PluginInfo {
    fn permits(&self, permission: &str) -> bool {
        self.permissions.iter().any(|p| p == permission)
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Package<'a> {
    #[serde(borrow)]
    manifest: &'a RawValue,
    code: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct Manifest {
    api_version: u8,
    id: String,
    name: String,
    version: String,
    permissions: Vec<String>,
    hosts: Vec<String>,
    #[serde(default, deserialize_with = "present")]
    qualities: Option<Vec<String>>,
    #[serde(default, deserialize_with = "read_platform")]
    platform: Option<PlatformInfo>,
    #[serde(default, deserialize_with = "non_empty_objects")]
    contributes: Vec<Contribution>,
}

// Optional protocol fields may be omitted but not explicitly set to null.
fn present<'de, D: Deserializer<'de>, T: Deserialize<'de>>(
    deserializer: D,
) -> Result<Option<T>, D::Error> {
    T::deserialize(deserializer).map(Some)
}

fn read_platform<'de, D: Deserializer<'de>>(
    deserializer: D,
) -> Result<Option<PlatformInfo>, D::Error> {
    let raw = <&RawValue>::deserialize(deserializer)?;
    object(raw.get())
        .map(Some)
        .map_err(serde::de::Error::custom)
}

fn objects<'de, D: Deserializer<'de>, T: DeserializeOwned>(
    deserializer: D,
) -> Result<Vec<T>, D::Error> {
    // Owned raw values also work when consumers decode inspect() metadata
    // from a serde_json::Value rather than borrowed IPC input.
    Vec::<Box<RawValue>>::deserialize(deserializer)?
        .into_iter()
        .map(|value| object(value.get()).map_err(serde::de::Error::custom))
        .collect()
}

fn non_empty_objects<'de, D: Deserializer<'de>, T: DeserializeOwned>(
    deserializer: D,
) -> Result<Vec<T>, D::Error> {
    let items = objects(deserializer)?;
    if items.is_empty() {
        return Err(serde::de::Error::custom("扩展声明不能为空"));
    }
    Ok(items)
}

fn valid_quality(quality: &str) -> bool {
    (1..=32).contains(&quality.len())
        && quality
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

// Derived Serde structs also accept positional arrays. Require named fields
// and deserialize from the original JSON so duplicate keys are rejected.
fn object<'a, T: Deserialize<'a>>(json: &'a str) -> Result<T, String> {
    if !json.trim_start().starts_with('{') {
        return Err("插件包和清单必须为 JSON 对象".into());
    }
    serde_json::from_str(json).map_err(|_| "插件格式无效，请检查清单字段和代码字符串".into())
}

fn parse(input: &str) -> Result<(PluginInfo, String), String> {
    if input.len() > MAX_PACKAGE_BYTES {
        return Err("插件文件超过 256 KiB".into());
    }
    // Use RawValue before examining the outer shape. Deserializing through a
    // JSON map would discard duplicate keys before the strict checks.
    let fields: OuterFields = object(input)?;
    let (payload, publisher_key) = if fields.signed() {
        signature::verify(input).map(|(payload, key)| (payload, Some(key)))?
    } else {
        (input.to_owned(), None)
    };
    let package: Package = object(&payload)?;
    let manifest: Manifest = object(package.manifest.get())?;
    if !policy::valid_id(&manifest.id)
        || !policy::valid_name(&manifest.name)
        || manifest.version.len() > 64
        || semver::Version::parse(&manifest.version).is_err()
    {
        return Err("请检查插件标识、名称和语义版本号".into());
    }
    match manifest.api_version {
        1 if manifest.permissions == ["audio.resolve"]
            && manifest.platform.is_none()
            && manifest.contributes.is_empty() =>
        {
            policy::validate_hosts(&manifest.hosts)?
        }
        2 => extensions::validate(&manifest)?,
        _ => return Err("不支持的插件版本或清单权限".into()),
    }
    if let Some(qualities) = &manifest.qualities
        && (!(1..=16).contains(&qualities.len())
            || qualities.iter().enumerate().any(|(index, quality)| {
                !valid_quality(quality) || qualities[..index].contains(quality)
            }))
    {
        return Err("请声明 1 至 16 个互不重复的有效音质档位".into());
    }
    if manifest.api_version == 2
        && manifest.platform.is_none()
        && !manifest
            .permissions
            .iter()
            .any(|p| matches!(p.as_str(), "ai.classify" | "recommend.rank"))
    {
        if !package.code.is_empty() {
            return Err("纯界面扩展不可包含脚本".into());
        }
    } else if package.code.trim().is_empty() || package.code.contains('\0') {
        return Err("请提供有效的 JavaScript 函数".into());
    }
    Ok((
        PluginInfo {
            id: manifest.id,
            name: manifest.name,
            version: manifest.version,
            hosts: manifest.hosts,
            permissions: manifest.permissions,
            qualities: manifest.qualities,
            publisher_key,
            platform: manifest.platform,
            contributes: manifest.contributes,
        },
        package.code,
    ))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct OuterFields<'a> {
    // Keep null as a present field. Any envelope field requires verification.
    #[serde(default, borrow, deserialize_with = "present")]
    payload: Option<&'a RawValue>,
    #[serde(default, borrow, deserialize_with = "present")]
    signature: Option<&'a RawValue>,
    #[serde(default, rename = "manifest")]
    _manifest: Option<serde::de::IgnoredAny>,
    #[serde(default, rename = "code")]
    _code: Option<serde::de::IgnoredAny>,
}

impl OuterFields<'_> {
    fn signed(&self) -> bool {
        self.payload.is_some() || self.signature.is_some()
    }
}

/// Read the permission prompt without compiling or executing untrusted code.
pub fn inspect(package: &str) -> Result<PluginInfo, String> {
    parse(package).map(|(info, _)| info)
}

/// Execute one resolver with public track metadata only. The caller must run
/// this in a disposable worker with a hard deadline. VM interrupts are cooperative.
pub fn resolve(package: &str, title: &str, artist: &str, quality: &str) -> Result<String, String> {
    resolve_track(package, title, artist, quality, None)
}

pub fn resolve_track(
    package: &str,
    title: &str,
    artist: &str,
    quality: &str,
    track_id: Option<&str>,
) -> Result<String, String> {
    let (manifest, code) = parse(package)?;
    if !manifest.permits("audio.resolve") {
        return Err("插件未声明音频解析权限".into());
    }
    if title.trim().is_empty()
        || title.len() > 1024
        || artist.len() > 1024
        || !valid_quality(quality)
        || track_id.is_some_and(|id| {
            id.trim().is_empty() || id.len() > 1024 || id.chars().any(char::is_control)
        })
    {
        return Err("请检查曲名、歌手和音质参数".into());
    }
    if manifest
        .qualities
        .as_ref()
        .is_some_and(|qualities| !qualities.iter().any(|q| q == quality))
    {
        return Err("音源不支持所选音质".into());
    }

    with_runtime(|ctx| {
        let input = Object::new(ctx.clone()).map_err(|_| "无法初始化插件参数")?;
        if manifest.platform.is_some() {
            input
                .set("operation", "resolve")
                .map_err(|_| "无法传入插件操作")?;
        }
        for (key, value) in [("title", title), ("artist", artist), ("quality", quality)] {
            input.set(key, value).map_err(|_| "无法传入插件参数")?;
        }
        if let Some(track_id) = track_id {
            input
                .set("trackId", track_id)
                .map_err(|_| "无法传入插件曲目 ID")?;
        }
        let resolver = entry(&ctx, &code)?;
        // Never coerce arbitrary return values or render a thrown JS object.
        let result: rquickjs::String = resolver
            .call((input,))
            .map_err(|_| "音源解析失败，请检查曲目或插件代码")?;
        let bytes = result
            .to_cstring()
            .and_then(|s| s.validate())
            .map_err(|_| "音源返回的地址编码无效")?;
        validate_url(bytes.as_str(), &manifest.hosts)
    })
}

/// Pure, synchronous object-in / object-out transforms. Keep exception text
/// and arbitrary plugin return values inside the disposable runtime.
fn with_object<T>(
    code: &str,
    input: Vec<u8>,
    failed: &'static str,
    read: impl for<'js> FnOnce(Object<'js>) -> Result<T, String>,
) -> Result<T, String> {
    with_runtime(|ctx| {
        let input = ctx.json_parse(input).map_err(|_| failed)?;
        let provider = entry(&ctx, code)?;
        let value: rquickjs::Value = provider.call((input,)).map_err(|_| failed)?;
        if !value.is_object() || value.is_array() || value.is_promise() || value.is_function() {
            return Err(failed.into());
        }
        read(value.into_object().ok_or(failed)?)
    })
}

fn call_object(
    code: &str,
    input: Vec<u8>,
    limit: usize,
    failed: &'static str,
) -> Result<String, String> {
    with_object(code, input, failed, |object| {
        let encoded = object
            .ctx()
            .json_stringify(object.as_value())
            .ok()
            .flatten()
            .ok_or(failed)?;
        let bytes = encoded
            .to_cstring()
            .and_then(|s| s.validate())
            .map_err(|_| failed)?;
        if bytes.as_str().len() > limit {
            return Err("插件返回的数据过大".into());
        }
        Ok(bytes.as_str().to_owned())
    })
}

fn entry<'js>(ctx: &Ctx<'js>, code: &str) -> Result<Function<'js>, String> {
    ctx.eval(format!("({code}\n)"))
        .map_err(|_| "插件代码必须是一个 JavaScript 函数表达式".into())
}

fn with_runtime<T>(
    execute: impl for<'js> FnOnce(Ctx<'js>) -> Result<T, String>,
) -> Result<T, String> {
    let runtime = Runtime::new().map_err(|_| "无法创建插件运行时")?;
    runtime.set_memory_limit(HEAP_BYTES);
    runtime.set_max_stack_size(STACK_BYTES);
    let deadline = Instant::now() + TIME_LIMIT;
    runtime.set_interrupt_handler(Some(Box::new(move || Instant::now() >= deadline)));

    // No module loader, host functions, file/network libraries, timers or
    // shared memory. Do not run the job queue. A source must return synchronously.
    type Builtins = (
        intrinsic::Eval,
        intrinsic::Json,
        intrinsic::RegExp,
        intrinsic::MapSet,
        intrinsic::Promise,
    );
    let context = Context::custom::<Builtins>(&runtime).map_err(|_| "无法初始化插件上下文")?;
    let result = context.with(execute);
    if Instant::now() >= deadline {
        return Err("音源解析超时".into());
    }
    result
}
