//! One untrusted package per process. The parent sends one JSON request, closes
//! stdin and enforces a hard deadline independent of the JavaScript interrupt.
#![forbid(unsafe_code)]

use std::io::{self, Read, Write};

use serde::Deserialize;
use serde_json::{Value, json};
use xl_plugin_runtime::{
    Candidate, CatalogRequest, ClassifyRequest, catalog, classify, describe, inspect, rank,
    resolve_track,
};

const MAX_BYTES: usize = 540 * 1024;
// Allow for an escaped 256 KiB package and 24 triples of escaped UTF-8 fields.
const MAX_CLASSIFY_BYTES: usize = 640 * 1024;
// A catalog continuation can also carry a JSON document escaped inside
// the IPC message. The runtime separately limits its decoded byte length.
const MAX_CATALOG_BYTES: usize = 2252 * 1024;

#[derive(Deserialize)]
#[serde(tag = "action", rename_all = "lowercase", deny_unknown_fields)]
enum Request {
    Inspect {
        package: String,
    },
    Describe {
        package: String,
    },
    Classify {
        package: String,
        #[serde(flatten)]
        request: ClassifyRequest,
    },
    Rank {
        package: String,
        candidates: Vec<Candidate>,
    },
    Resolve {
        package: String,
        title: String,
        artist: String,
        quality: String,
        #[serde(rename = "trackId")]
        track_id: Option<String>,
    },
    Catalog {
        package: String,
        #[serde(flatten)]
        request: CatalogRequest,
    },
}

fn run() -> Result<Value, String> {
    let mut input = Vec::new();
    io::stdin()
        .lock()
        .take((MAX_CATALOG_BYTES + 1) as u64)
        .read_to_end(&mut input)
        .map_err(|_| "无法读取音源请求")?;
    if input.len() > MAX_CATALOG_BYTES {
        return Err("平台请求超过 2252 KiB".into());
    }
    // Internally tagged enums can also be decoded from positional arrays.
    // Require the actual JSON object envelope before dispatching any action.
    if !input.trim_ascii_start().starts_with(b"{") {
        return Err("音源请求格式无效".into());
    }
    let request = serde_json::from_slice(&input).map_err(|_| "音源请求格式无效")?;
    match &request {
        Request::Classify { .. } if input.len() > MAX_CLASSIFY_BYTES => {
            return Err("分类请求超过 640 KiB".into());
        }
        Request::Catalog { .. } | Request::Classify { .. } => {}
        _ if input.len() > MAX_BYTES => return Err("音源请求超过 540 KiB".into()),
        _ => {}
    }
    match request {
        Request::Rank {
            package,
            candidates,
        } => rank(&package, &candidates),
        Request::Inspect { package } => Ok(json!(inspect(&package)?)),
        Request::Describe { package } => describe(&package),
        Request::Classify { package, request } => classify(&package, &request),
        Request::Catalog { package, request } => catalog(&package, &request),
        Request::Resolve {
            package,
            title,
            artist,
            quality,
            track_id,
        } => Ok(json!(resolve_track(
            &package,
            &title,
            &artist,
            &quality,
            track_id.as_deref()
        )?)),
    }
}

fn main() {
    // Do not print private track data, script text or stack traces to stderr.
    std::panic::set_hook(Box::new(|_| {}));
    let reply = match std::panic::catch_unwind(run) {
        Ok(Ok(result)) => json!({ "result": result }),
        Ok(Err(error)) => json!({ "error": error }),
        Err(_) => json!({ "error": "音源进程异常" }),
    };
    let _ = writeln!(io::stdout().lock(), "{reply}");
}
