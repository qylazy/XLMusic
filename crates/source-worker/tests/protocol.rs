use std::io::Write;
use std::process::{Command, Stdio};

use serde_json::{Value, json};

const SAMPLE: &str = include_str!("../../../sdk/examples/bach.xlplugin");
const SIGNED: &str = include_str!("../../../sdk/examples/bach-signed.xlplugin");

fn send(bytes: &[u8]) -> Value {
    let mut worker = Command::new(env!("CARGO_BIN_EXE_xl-source-worker"))
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    worker.stdin.take().unwrap().write_all(bytes).unwrap();
    let output = worker.wait_with_output().unwrap();
    assert!(output.status.success());
    assert!(output.stderr.is_empty());
    let stdout = String::from_utf8(output.stdout).unwrap();
    assert_eq!(stdout.lines().count(), 1);
    assert!(stdout.ends_with('\n'));
    let reply: Value = serde_json::from_str(&stdout).unwrap();
    assert_eq!(reply.as_object().unwrap().len(), 1);
    reply
}

#[test]
fn can_inspect_and_resolve_in_separate_processes() {
    let request = json!({"action":"inspect","package": SAMPLE});
    let reply = send(request.to_string().as_bytes());
    assert_eq!(reply["result"]["id"], "org.xlmusic.bach");
    assert_eq!(reply["result"]["hosts"], json!(["upload.wikimedia.org"]));
    assert!(reply["result"].get("code").is_none());

    let request = json!({"action":"resolve","package":SAMPLE,"title":"巴赫前奏曲","artist":"Chris","quality":"standard"});
    let reply = send(request.to_string().as_bytes());
    assert!(
        reply["result"]
            .as_str()
            .unwrap()
            .ends_with("Played_by_Chris.ogg")
    );
}

#[test]
fn worker_checks_signature_again_for_resolution_and_accepts_scoped_track_id() {
    let inspect = json!({"action":"inspect","package":SIGNED});
    let result = send(inspect.to_string().as_bytes());
    assert_eq!(result["result"]["qualities"], json!(["standard"]));
    assert!(result["result"]["publisherKey"].is_string());

    let mut altered: Value = serde_json::from_str(SIGNED).unwrap();
    altered["signature"]["value"] = json!("invalid signature");
    let resolve = json!({"action":"resolve","package":altered.to_string(),"title":"BWV 1007","artist":"Chris","quality":"standard"});
    assert_eq!(
        send(resolve.to_string().as_bytes())["error"],
        "音源发布者签名无效"
    );

    let mut source: Value = serde_json::from_str(SAMPLE).unwrap();
    source["code"] = json!("({trackId}) => 'https://upload.wikimedia.org/' + trackId");
    let resolve = json!({"action":"resolve","package":source.to_string(),"title":"track","artist":"","quality":"standard","trackId":"123"});
    assert_eq!(
        send(resolve.to_string().as_bytes())["result"],
        "https://upload.wikimedia.org/123"
    );
}

#[test]
fn rejects_extra_commands_and_invalid_input() {
    let inspect = json!({"action":"inspect","package": SAMPLE}).to_string();
    for request in [
        vec![0xff],
        vec![],
        format!("{inspect}\n{inspect}").into_bytes(),
        json!({"action":"inspect","package": SAMPLE,"secret":"token"})
            .to_string()
            .into_bytes(),
        json!({"action":"resolve","package": SAMPLE})
            .to_string()
            .into_bytes(),
        json!({"action":"fetch","package": SAMPLE})
            .to_string()
            .into_bytes(),
    ] {
        assert_eq!(send(&request)["error"], "音源请求格式无效");
    }
}

#[test]
fn accepts_exactly_540_kib_and_rejects_one_byte_more() {
    let mut input = json!({"action":"inspect","package": SAMPLE})
        .to_string()
        .into_bytes();
    input.resize(540 * 1024, b' ');
    assert!(send(&input)["result"].is_object());
    input.push(b' ');
    assert_eq!(send(&input)["error"], "音源请求超过 540 KiB");
}

#[test]
fn exceptions_and_timeout_never_echo_private_values() {
    for code in [
        "() => { throw Error('SENSITIVE') }",
        "() => { for (;;) {} }",
    ] {
        let mut plugin: Value = serde_json::from_str(SAMPLE).unwrap();
        plugin["code"] = json!(code);
        let request = json!({"action":"resolve","package": plugin.to_string(),"title":"SENSITIVE","artist":"","quality":"high"});
        let reply = send(request.to_string().as_bytes());
        assert!(!reply["error"].as_str().unwrap().contains("SENSITIVE"));
    }
}

fn catalog_packet() -> Value {
    let package = json!({
        "manifest":{
            "apiVersion":2, "name":"城市音乐","id":"org.example.radio","version":"1.0.0",
            "hosts":["radio.example.org"],"permissions":["search.tracks","catalog.fetch","ui.extend"],
            "platform":{"badge":"FM","color":"#3377aa"},
            "contributes":[{"slot":"navigation","op":"remove","id":"history"}]
        },
        "code":r#"(r) => {
            if (Object.keys(r).some(k => !['operation','query','offset','limit','response'].includes(k))) throw 0;
            if (r.response === undefined) return {url:'https://radio.example.org/?q='+encodeURIComponent(r.query)};
            return {items:[{id:String(r.offset),name:JSON.parse(r.response).name}],nextOffset:r.offset+r.limit};
        }"#
    });
    json!({"action":"catalog","package":package.to_string(),"operation":"search","offset":1,"limit":2,"query":"A & B"})
}

#[test]
fn platform_requests_transport_only_allowed_fields_and_one_json_step() {
    let mut packet = catalog_packet();
    let inspect = json!({"action":"inspect","package":packet["package"]});
    let metadata = send(inspect.to_string().as_bytes());
    assert_eq!(metadata["result"]["platform"]["badge"], "FM");
    assert_eq!(metadata["result"]["contributes"][0]["op"], "remove");
    assert!(metadata["result"].get("code").is_none());
    let first = send(packet.to_string().as_bytes());
    assert_eq!(
        first["result"],
        json!({"url":"https://radio.example.org/?q=A%20%26%20B"})
    );
    packet["response"] = json!(json!({"name":"蓝色"}).to_string());
    let second = send(packet.to_string().as_bytes());
    assert_eq!(
        second["result"],
        json!({"items":[{"id":"1","name":"蓝色"}],"nextOffset":3})
    );
}

#[test]
fn rejects_unknown_duplicate_or_misplaced_catalog_fields() {
    let packet = catalog_packet();
    for (field, value) in [
        ("secret", json!("PRIVATE")),
        ("offset", json!(-1)),
        ("limit", json!("1")),
        ("query", json!(null)),
        ("section", json!("favorites")),
        ("operation", json!("resolve")),
        ("response", json!({"not":"string"})),
        ("response", json!("not JSON PRIVATE")),
    ] {
        let mut bad = packet.clone();
        bad[field] = value;
        let reply = send(bad.to_string().as_bytes());
        assert!(reply["error"].is_string(), "{field}");
        assert!(!reply.to_string().contains("PRIVATE"));
    }
    for key in ["operation", "query", "action", "package"] {
        let duplicate = format!(r#"{{"{key}":{},"#, packet[key]) + &packet.to_string()[1..];
        assert!(send(duplicate.as_bytes())["error"].is_string(), "{key}");
    }
}

#[test]
fn catalog_bound_distinguishes_ipc_escaping_from_decoded_response_size() {
    let mut packet = catalog_packet();
    let document = "{\"name\":\"测试\"}";
    packet["response"] = json!(document.to_owned() + &" ".repeat(256 * 1024 - document.len()));
    let mut input = packet.to_string().into_bytes();
    input.resize(2252 * 1024, b' ');
    assert!(send(&input)["result"].is_object());
    input.push(b' ');
    assert!(send(&input)["error"].is_string());
    packet["response"] = json!(packet["response"].as_str().unwrap().to_string() + " ");
    assert!(send(packet.to_string().as_bytes())["error"].is_string());
}

const CLASSIFIER: &str = include_str!("../../../sdk/examples/classifier.xlplugin");

fn classify_packet() -> Value {
    json!({"action":"classify","package":CLASSIFIER,"mode":"genre",
        "tracks":[{"title":"PRIVATE_TRACK","artist":"A","album":"Jazz Session"},
                  {"title":"无标签","artist":"B","album":""}]})
}

#[test]
fn describe_and_classify_use_only_named_fields_without_echoing_metadata() {
    let description = json!({"action":"describe","package":CLASSIFIER});
    let reply = send(description.to_string().as_bytes());
    assert!(reply["result"]["modes"].is_array());
    assert!(reply["result"].get("code").is_none());
    let mut request = classify_packet();
    let offline = send(request.to_string().as_bytes());
    assert_eq!(offline, json!({"result":{"labels":["爵士",null]}}));
    request["predictions"] = json!([null, "摇滚"]);
    assert_eq!(
        send(request.to_string().as_bytes()),
        json!({"result":{"labels":["爵士","摇滚"]}})
    );

    let mut bad = vec![
        json!(["describe", CLASSIFIER]),
        json!({"action":"describe","package":CLASSIFIER,"tracks":[]}),
        json!({"action":"describe","package":SAMPLE}),
        json!({"action":"classify","package":CLASSIFIER,"mode":"genre"}),
    ];
    for (field, value) in [
        ("package", json!(SAMPLE)),
        ("action", json!("validate")),
        ("operation", json!("classify")),
        ("labels", json!(["爵士", "摇滚"])),
        ("prompt", json!("PRIVATE_PROMPT")),
        ("mode", json!("undeclared")),
        (
            "tracks",
            json!([["PRIVATE_TRACK", "artist", "album"], ["", "", ""]]),
        ),
        ("predictions", json!(null)),
        ("predictions", json!([null, "PRIVATE_PROMPT"])),
    ] {
        let mut packet = request.clone();
        packet[field] = value;
        bad.push(packet);
    }
    let mut path = request.clone();
    path["tracks"][0]["path"] = json!("/PRIVATE_TRACK");
    bad.push(path);
    for packet in bad {
        let reply = send(packet.to_string().as_bytes());
        assert!(reply["error"].is_string());
        assert!(!reply.to_string().contains("PRIVATE"));
    }
    for key in ["action", "package", "mode", "tracks", "predictions"] {
        let dup = format!(r#"{{"{key}":{},"#, request[key]) + &request.to_string()[1..];
        assert!(send(dup.as_bytes())["error"].is_string(), "{key}");
    }
    let duplicate = request.to_string().replacen(
        r#""title":"PRIVATE_TRACK""#,
        r#""title":"PRIVATE_TRACK","title":"duplicate""#,
        1,
    );
    assert!(send(duplicate.as_bytes())["error"].is_string());
}

#[test]
fn classifier_failures_are_bounded_and_redacted_in_the_worker() {
    for code in [
        "r => { throw Error('PRIVATE_SCRIPT') }",
        "r => { if (r.operation === 'describe') return {modes:[{id:'genre',title:'曲风',labels:['爵士','摇滚']}]}; throw Error(r.tracks[0].title); }",
        "r => { if (r.operation === 'describe') return {modes:[{id:'genre',title:'曲风',labels:['爵士','摇滚']}]}; return {labels:[r.tracks[0].title,null]}; }",
        "r => ({ get modes() { for (;;) {} } })",
        "r => ({modes:[{id:'genre',title:'曲风',labels:['爵士','摇滚']}], raw:'PRIVATE_SCRIPT'})",
    ] {
        let mut plugin: Value = serde_json::from_str(CLASSIFIER).unwrap();
        plugin["code"] = json!(code);
        let mut request = classify_packet();
        request["package"] = json!(plugin.to_string());
        let reply = send(request.to_string().as_bytes());
        assert!(reply["error"].is_string());
        assert!(!reply.to_string().contains("PRIVATE"));
    }
}

#[test]
fn classify_bound_allows_maximum_escaped_batch_without_raising_other_limits() {
    let mut pkg: Value = serde_json::from_str(CLASSIFIER).unwrap();
    let code = "r => r.operation === 'describe' ? {modes:[{id:'genre',title:'曲风',labels:['爵士','摇滚']}]} : {labels:r.predictions} /*";
    pkg["code"] = json!(format!("{code}*/"));
    let budget = 256 * 1024 - pkg.to_string().len();
    pkg["code"] = json!(format!(
        "{code}{}{}*/",
        "\\".repeat(budget / 2),
        " ".repeat(budget % 2)
    ));
    let package = pkg.to_string();
    assert_eq!(package.len(), 256 * 1024);
    let field = "\"".repeat(256);
    let tracks = vec![json!({"title":field,"artist":field,"album":field}); 24];
    let labels = vec!["摇滚"; 24];
    let mut input=json!({"action":"classify","package":package,"mode":"genre","tracks":tracks,"predictions":labels}).to_string().into_bytes();
    assert!(input.len() > 540 * 1024);
    input.resize(640 * 1024, b' ');
    assert_eq!(send(&input), json!({"result":{"labels":labels}}));
    input.push(b' ');
    assert_eq!(send(&input)["error"], "分类请求超过 640 KiB");
}
