use serde_json::{Value, json};
use xl_plugin_runtime::{MAX_PACKAGE_BYTES, inspect, resolve, resolve_track, validate_url};

const SAMPLE: &str = include_str!("../../../sdk/examples/bach.xlplugin");
const SIGNED: &str = include_str!("../../../sdk/examples/bach-signed.xlplugin");

fn source(code: &str) -> Value {
    let mut data: Value = serde_json::from_str(SAMPLE).unwrap();
    data["code"] = json!(code);
    data
}

fn run(code: &str) -> Result<String, String> {
    resolve(&source(code).to_string(), "曲目", "歌手", "standard")
}

#[test]
fn example_resolves_offline_and_declines_other_songs() {
    let info = inspect(SAMPLE).unwrap();
    assert_eq!(info.id, "org.xlmusic.bach");
    assert_eq!(info.hosts, ["upload.wikimedia.org"]);
    let url = resolve(SAMPLE, "BWV 1007", "Chris", "standard").unwrap();
    assert!(url.starts_with("https://upload.wikimedia.org/"));
    assert!(url.ends_with("Played_by_Chris.ogg"));
    assert_eq!(url, resolve(SAMPLE, "巴赫前奏曲", "", "high").unwrap());
    assert!(resolve(SAMPLE, "其他曲目", "", "standard").is_err());
}

#[test]
fn quality_capabilities_and_track_ids_are_enforced_before_running_code() {
    let mut package = source(
        "({quality, trackId}) => 'https://upload.wikimedia.org/' + quality + '/' + encodeURIComponent(trackId)",
    );
    package["manifest"]["qualities"] = json!(["lossless", "hi-res"]);
    let content = package.to_string();
    assert_eq!(
        inspect(&content).unwrap().qualities.unwrap(),
        ["lossless", "hi-res"]
    );
    assert_eq!(
        resolve_track(&content, "曲目", "", "hi-res", Some("曲/A")).unwrap(),
        "https://upload.wikimedia.org/hi-res/%E6%9B%B2%2FA"
    );
    assert_eq!(
        resolve(&content, "曲目", "", "standard").unwrap_err(),
        "音源不支持所选音质"
    );
    for bad in ["", " ", "line\n2", &"a".repeat(1025)] {
        assert!(resolve_track(&content, "曲目", "", "hi-res", Some(bad)).is_err());
    }
    for bad in [
        json!(null),
        json!([]),
        json!(["high", "high"]),
        json!(["bad?"]),
    ] {
        package["manifest"]["qualities"] = bad;
        assert!(inspect(&package.to_string()).is_err());
    }
    assert!(inspect(SAMPLE).unwrap().qualities.is_none());
}

#[test]
fn signed_example_verifies_offline_and_authenticates_every_payload_byte() {
    let info = inspect(SIGNED).unwrap();
    let mut signed: Value = serde_json::from_str(SIGNED).unwrap();
    assert_eq!(info.id, "org.xlmusic.bach.signed");
    assert_eq!(
        info.publisher_key.as_deref(),
        signed["signature"]["publicKey"].as_str()
    );
    assert!(inspect(SAMPLE).unwrap().publisher_key.is_none());
    assert!(resolve(SIGNED, "BWV 1007", "Chris", "standard").is_ok());

    let payload = signed["payload"].as_str().unwrap().to_owned();
    for modified in [
        format!("{payload}\n"),
        payload.replace("bach.signed", "bach.other"),
        payload.replace("upload.wikimedia.org", "audio.example.org"),
        payload.replace("1.0.0", "2.0.0"),
        payload.replace("standard", "high"),
        payload.replace("Unknown track", "Unexpected track"),
    ] {
        signed["payload"] = json!(modified);
        let altered = signed.to_string();
        assert!(inspect(&altered).is_err());
        assert_eq!(
            resolve(&altered, "BWV 1007", "Chris", "standard").unwrap_err(),
            "音源发布者签名无效"
        );
    }
    signed["payload"] = json!(payload);
    signed["signature"]["publicKey"] = json!("AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=");
    assert!(inspect(&signed.to_string()).is_err());
    signed["signature"] = json!(null);
    assert!(inspect(&signed.to_string()).is_err());
    assert!(
        inspect(&SIGNED.replace("\"signature\":", "\"signature\": null, \"signature\":")).is_err()
    );
}

#[test]
fn installation_only_reads_metadata_and_rejects_ambiguous_packages() {
    assert!(inspect(&source("(() => { throw 0 })()").to_string()).is_ok());
    assert!(inspect(&" ".repeat(MAX_PACKAGE_BYTES + 1)).is_err());
    assert!(inspect(&SAMPLE.replace("\"id\":", "\"id\": \"test.plugin\", \"id\":")).is_err());
    assert!(inspect(&SAMPLE.replace("\"code\":", "\"other\": 1, \"code\":")).is_err());
    assert!(inspect(&source("   ").to_string()).is_err());
    let package = source("() => null");
    assert!(inspect(&json!([package["manifest"], package["code"]]).to_string()).is_err());
    for (field, value) in [
        ("apiVersion", json!(2)),
        ("id", json!("../bad")),
        ("id", json!("com1.source")),
        ("name", json!("隐\u{202e}藏")),
        ("version", json!("1")),
        ("permissions", json!([])),
        ("permissions", json!(["audio.resolve", "fs.read"])),
        ("permissions", json!(["network"])),
        ("command", json!("bad")),
        ("hosts", json!([])),
        ("hosts", json!(["media.example.org", "media.example.org"])),
    ] {
        let mut package = source("() => null");
        package["manifest"][field] = value;
        assert!(inspect(&package.to_string()).is_err(), "{field}");
    }
}

#[test]
fn manifest_requires_named_fields() {
    let mut package = source("() => null");
    package["manifest"] = json!([
        1,
        "org.demo",
        "Demo",
        "1.0.0",
        ["audio.resolve"],
        ["media.example.org"]
    ]);
    assert!(inspect(&package.to_string()).is_err());
}

#[test]
fn permissions_are_exact_domains_without_addresses_or_wildcards() {
    for host in [
        "localhost",
        "127.0.0.1",
        "[::1]",
        "0x7f000001",
        "server.local",
        "intranet.internal",
        "a..com",
        "media.example.org.",
        "https://media.example.org",
        "media.example.org:443",
        "*.example.org",
        "media.example.org/api",
        "EXAMPLE.COM",
        "a@media.example.org",
    ] {
        let mut package = source("() => null");
        package["manifest"]["hosts"] = json!([host]);
        assert!(inspect(&package.to_string()).is_err(), "{host}");
    }
}

#[test]
fn return_value_must_be_a_declared_https_origin() {
    let hosts = ["media.example.org".to_string()];
    for url in [
        "file:///a.flac",
        "http://media.example.org/a",
        "https://other.org/a",
        "https://a.media.example.org/a",
        "https://media.example.org.other.org",
        "https://media.example.org:444/a",
        "https://user@media.example.org/a",
        "https://@media.example.org/a",
        "https://media.example.org@other.org",
        "https://media%2eexample.org",
        "https:////media.example.org/a",
        "https://media.example.org\\@other.org",
        "https://media.example.org/audio#info",
        "https://media.example.org/\n",
        "https://media.example.org/\0",
    ] {
        assert!(validate_url(url, &hosts).is_err(), "{url}");
    }
    assert!(validate_url("https://127.0.0.1/a", &["127.0.0.1".into()]).is_err());
    assert!(run("() => 'https://unlisted.example.org/a.flac'").is_err());
    assert!(run("() => 'https://upload.wikimedia.org/' + 'a'.repeat(8192)").is_err());
}

#[test]
fn track_data_is_not_source_code_and_inputs_are_bounded() {
    let package = source("({title,artist,quality}) => 'https://upload.wikimedia.org/' + encodeURIComponent(title) + '/' + encodeURIComponent(artist) + '?q=' + quality").to_string();
    assert_eq!(
        resolve(&package, "';throw 0;//", "A&B", "high").unwrap(),
        "https://upload.wikimedia.org/'%3Bthrow%200%3B%2F%2F/A%26B?q=high"
    );
    assert!(resolve(&package, "  ", "", "high").is_err());
    assert!(resolve(&package, "a", &"b".repeat(1025), "high").is_err());
    assert!(resolve(&package, "a", "", "&q=high").is_err());
}

#[test]
fn each_invocation_starts_clean_and_has_no_io_apis() {
    let code = r#"() => {
      const forbidden = ['fetch','XMLHttpRequest','WebSocket','process','require',
        'Deno','Bun','std','os','fs','console','print','load','setTimeout','Atomics',
        'SharedArrayBuffer','WebAssembly','document','window','alreadyRan']
      if (forbidden.some(key => key in globalThis)) throw new Error()
      globalThis.alreadyRan = true
      return 'https://upload.wikimedia.org/demo.ogg'
    }"#;
    for _ in 0..2 {
        assert_eq!(run(code).unwrap(), "https://upload.wikimedia.org/demo.ogg");
    }
}

#[test]
fn invalid_code_async_results_and_exceptions_are_contained() {
    for code in [
        "syntax error",
        "123",
        "() => null",
        "() => ({ toString(){ throw 0 } })",
        "async () => 'https://upload.wikimedia.org/a.ogg'",
        "() => import('std')",
        "() => { throw new Error('private text') }",
        "() => { function recurse(){ recurse() } recurse() }",
    ] {
        let error = run(code).unwrap_err();
        assert!(!error.contains("private text"));
    }
}

#[test]
fn enforces_heap_budget_before_resolver_can_return_a_valid_url() {
    // JS must allocate this string even though the final URL would be short.
    let code = "() => 'https://upload.wikimedia.org/' + 'a'.repeat(16 * 1024 * 1024).length";
    assert!(run(code).is_err());
    assert!(run("() => 'https://upload.wikimedia.org/a'").is_ok());
}

#[test]
fn interrupts_infinite_loops_during_initialization_and_resolution() {
    for code in ["(() => { for (;;) {} })()", "() => { while (true) {} }"] {
        assert_eq!(run(code).unwrap_err(), "音源解析超时");
    }
    assert!(run("() => 'https://upload.wikimedia.org/a'").is_ok());
}
