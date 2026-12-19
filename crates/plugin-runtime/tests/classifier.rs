use base64::prelude::*;
use ed25519_dalek::{Signer, SigningKey};
use serde_json::{Value, json};
use xl_plugin_runtime::{catalog, classify, describe, inspect, resolve};

const EXAMPLE: &str = include_str!("../../../sdk/examples/classifier.xlplugin");
const MODES: &str = r#"{modes:[{id:'tone',title:'音色',labels:['明亮','浑厚']},{id:'pace',title:'节奏',labels:['快速','慢速']}]}"#;

fn package(code: &str) -> Value {
    let mut plugin: Value = serde_json::from_str(EXAMPLE).unwrap();
    plugin["code"] = json!(code);
    plugin
}

fn script(output: &str) -> String {
    package(&format!(
        "r => r.operation === 'describe' ? ({MODES}) : ({output})"
    ))
    .to_string()
}

fn batch() -> Value {
    json!({"mode":"tone", "tracks":[
        {"title":"01","artist":"AC/DC","album":"乐队"},
        {"title":"02","artist":"","album":""}
    ]})
}

fn run(package: &str, request: Value) -> Result<Value, String> {
    classify(
        package,
        &serde_json::from_value(request).map_err(|_| "bad IPC")?,
    )
}

#[test]
fn classifier_permissions_are_exclusive_and_order_independent() {
    let mut valid = package("() => {throw 'not evaluated at inspect'}");
    valid["manifest"]["permissions"]
        .as_array_mut()
        .unwrap()
        .reverse();
    valid["manifest"]["contributes"][0]["id"] = json!("tone_1");
    valid["manifest"]["contributes"][0]["icon"] = json!("star");
    valid["manifest"]["contributes"][0]["label"] = json!("音色");
    valid["manifest"]["contributes"][0]
        .as_object_mut()
        .unwrap()
        .remove("position");
    let info = inspect(&valid.to_string()).unwrap();
    assert!(info.hosts.is_empty());
    assert!(info.platform.is_none());
    assert!(info.qualities.is_none());
    assert_eq!(info.permissions.len(), 4);
    assert!(
        !serde_json::to_string(&info)
            .unwrap()
            .contains("not evaluated")
    );
    for i in 0..4 {
        let mut bad = valid.clone();
        bad["manifest"]["permissions"]
            .as_array_mut()
            .unwrap()
            .remove(i);
        assert!(inspect(&bad.to_string()).is_err());
    }
    for extra in [
        "ai.classify",
        "catalog.fetch",
        "search.tracks",
        "audio.resolve",
        "library.playlists",
    ] {
        let mut bad = valid.clone();
        bad["manifest"]["permissions"]
            .as_array_mut()
            .unwrap()
            .push(json!(extra));
        assert!(inspect(&bad.to_string()).is_err());
    }
    for (key, bad) in [
        ("apiVersion", json!(1)),
        ("platform", json!({"badge":"FM","color":"#ff7711"})),
        ("hosts", json!(["radio.example.org"])),
        ("qualities", json!(["standard"])),
        ("contributes", json!([])),
        (
            "contributes",
            json!([valid["manifest"]["contributes"][0],{"slot":"navigation","op":"remove","id":"history"}]),
        ),
    ] {
        let mut pkg = valid.clone();
        pkg["manifest"][key] = bad;
        assert!(inspect(&pkg.to_string()).is_err(), "{key}");
    }
    for (key, value) in [
        ("command", "open.queue"),
        ("slot", "trackMenu"),
        ("id", "history"),
        ("op", "modify"),
        ("icon", "unknown"),
    ] {
        let mut pkg = valid.clone();
        pkg["manifest"]["contributes"][0][key] = json!(value);
        assert!(inspect(&pkg.to_string()).is_err(), "{key}");
    }
    for code in ["", "   ", "a\0b"] {
        assert!(inspect(&package(code).to_string()).is_err());
    }

    let mut ui = package("");
    ui["manifest"]["permissions"] = json!(["ui.extend"]);
    assert!(inspect(&ui.to_string()).is_err());
    ui["manifest"]["contributes"][0]["command"] = json!("open.queue");
    assert!(inspect(&ui.to_string()).is_ok());
    for ordinary in [
        ui.to_string(),
        include_str!("../../../sdk/examples/bach.xlplugin").to_owned(),
        include_str!("../../../sdk/examples/strings.xlplugin").to_owned(),
    ] {
        assert!(describe(&ordinary).is_err());
        assert!(run(&ordinary, batch()).is_err());
    }
    assert!(resolve(EXAMPLE, "track", "artist", "standard").is_err());
    let query =
        serde_json::from_value(json!({"operation":"playlists","offset":0,"limit":1})).unwrap();
    assert!(catalog(EXAMPLE, &query).is_err());
}

#[test]
fn sample_offline_and_model_predictions_preserve_input_order() {
    let modes = describe(EXAMPLE).unwrap();
    let genre = modes["modes"]
        .as_array()
        .unwrap()
        .iter()
        .find(|mode| mode["id"] == "genre")
        .unwrap();
    for name in ["流行", "摇滚", "爵士", "古典", "电子"] {
        assert!(genre["labels"].as_array().unwrap().contains(&json!(name)));
    }
    let mut request = json!({"mode":"genre","tracks":[
        {"title":"夜曲","artist":"A","album":"Jazz Session"},
        {"title":"无标签","artist":"B","album":""}
    ]});
    assert_eq!(
        run(EXAMPLE, request.clone()).unwrap(),
        json!({"labels":["爵士",null]})
    );
    request["predictions"] = json!([null, "流行"]);
    assert_eq!(
        run(EXAMPLE, request).unwrap(),
        json!({"labels":["爵士","流行"]})
    );
}

#[test]
fn signed_classifier_rechecks_payload_and_has_no_host_io_or_shared_context() {
    let payload=package(&format!(r#"r => {{
        const keys = Object.keys(r).sort().join(',');
        if (typeof fetch !== 'undefined' || typeof process !== 'undefined' ||
            typeof require !== 'undefined' || typeof std !== 'undefined' ||
            typeof os !== 'undefined' || typeof setTimeout !== 'undefined') throw 'io';
        if (r.operation === 'describe') {{
            if (keys !== 'operation') throw 'unexpected input';
            globalThis.wasDescribed = true;
            return {MODES};
        }}
        if (r.operation !== 'classify' || globalThis.wasDescribed ||
            r.tracks.some(t => Object.keys(t).sort().join(',') !== 'album,artist,title')) throw 'bad state';
        if (keys === 'mode,operation,tracks') return {{labels:r.tracks.map(t => t.title === '01' ? '明亮':null)}};
        if (keys !== 'mode,operation,predictions,tracks') throw 'unexpected input';
        return {{labels:r.predictions}};
    }}"#)).to_string();
    let key = SigningKey::from_bytes(&[17; 32]);
    let sig = key.sign(format!("XLMusic/source-plugin/v1\n{payload}").as_bytes());
    let mut signed = json!({"payload":payload,"signature":{
        "publicKey":BASE64_STANDARD.encode(key.verifying_key().as_bytes()),
        "value":BASE64_STANDARD.encode(sig.to_bytes())
    }});
    let source = signed.to_string();
    assert!(inspect(&source).unwrap().publisher_key.is_some());
    assert_eq!(describe(&source).unwrap()["modes"][0]["id"], "tone");
    let mut request = batch();
    assert_eq!(
        run(&source, request.clone()).unwrap(),
        json!({"labels":["明亮",null]})
    );
    request["mode"] = json!("pace");
    request["predictions"] = json!([null, "慢速"]);
    assert_eq!(
        run(&source, request.clone()).unwrap(),
        json!({"labels":[null,"慢速"]})
    );
    signed["payload"] = json!(payload.replace("慢速", "缓慢"));
    assert!(describe(&signed.to_string()).is_err());
    assert!(run(&signed.to_string(), request).is_err());
}

#[test]
fn modes_reject_ambiguous_malformed_or_unbounded_descriptions() {
    for output in [
        "null",
        "[]",
        "{}",
        "{modes:[]}",
        "{modes:null}",
        "{modes:Array(7).fill({})}",
        "{modes:[['a','A',['1','2']]]}",
        "{modes:[{id:'a',title:'A',labels:['1','2']},{id:'a',title:'B',labels:['1','2']}]}",
        "{modes:[{id:'a',title:'A',labels:['1','2']},{id:'b',title:'A',labels:['3','4']}]}",
        "{modes:[{id:'a',title:'A',labels:['1','2']}],extra:undefined}",
        "{modes:[{id:'a',title:'A',labels:['1','2'],prompt:'PRIVATE'}]}",
        "{modes:[{id:'a',title:'A',labels:['1','2']}],toJSON(){return {modes:[]}}}",
        "{modes:[{id:'a',title:'A',labels:['1','2']}],url:'https://example.org'}",
    ] {
        let pkg = package(&format!("() => ({output})")).to_string();
        assert!(describe(&pkg).is_err(), "{output}");
        assert!(run(&pkg, batch()).is_err());
    }
    for (key, bad) in [
        ("id", "null"),
        ("id", "'A'"),
        ("id", "'a'.repeat(33)"),
        ("id", "123"),
        ("title", "''"),
        ("title", "'a'.repeat(17)"),
        ("title", "'待确认'"),
        ("title", "'\\u202e'"),
        ("labels", "null"),
        ("labels", "['A']"),
        ("labels", "['A','A']"),
        ("labels", "['','B']"),
        ("labels", "['A','未分类']"),
        ("labels", "['待确认','B']"),
        ("labels", "['A',null]"),
        ("labels", "['A','B'.repeat(17)]"),
        ("labels", "['A', ' B']"),
        ("labels", "['A','https://x.com']"),
        ("labels", "Array.from({length:17},(_,i)=>String(i))"),
    ] {
        let pkg = package(&format!(
            "() => ({{modes:[{{id:'tone',title:'A',labels:['1','2'],{key}:{bad}}}]}})"
        ))
        .to_string();
        assert!(describe(&pkg).is_err(), "{key} {bad}");
    }
    let boundary = package(
        "() => ({modes:Array.from({length:6},(_,i)=>({id:'a'.repeat(31)+i,title:'声'.repeat(15)+i,labels:Array.from({length:16},(_,j)=>'🎵'.repeat(15)+String.fromCharCode(65+j))}))})",
    );
    assert_eq!(
        describe(&boundary.to_string()).unwrap()["modes"]
            .as_array()
            .unwrap()
            .len(),
        6
    );
}

#[test]
fn track_fields_and_predictions_are_bounded_and_scoped_to_the_chosen_mode() {
    let pkg = script("{labels:r.predictions || r.tracks.map(()=>null)}");
    let track = json!({"title":"🎵".repeat(64),"artist":"","album":""});
    let request =
        json!({"mode":"tone","tracks":vec![track.clone();24],"predictions":vec!["明亮";24]});
    assert_eq!(
        run(&pkg, request).unwrap(),
        json!({"labels":vec!["明亮";24]})
    );
    for (key, value) in [
        ("mode", json!("unknown")),
        ("mode", json!("Tone")),
        ("mode", json!(null)),
        ("tracks", json!([])),
        ("tracks", json!(vec![track; 25])),
        ("tracks", json!(null)),
        ("tracks", json!([["title", "", ""]])),
        ("tracks", json!([{"artist":"","title":""}])),
        (
            "tracks",
            json!([{"title":"","album":"","artist":"","path":"PRIVATE"}]),
        ),
        ("predictions", json!(null)),
        ("predictions", json!([])),
        ("predictions", json!(["明亮"])),
        ("predictions", json!(["明亮", "明亮", null])),
        ("predictions", json!(["快速", null])),
        ("predictions", json!([" 明亮", null])),
        ("predictions", json!([123, null])),
        ("predictions", json!([{"labels":[]},null])),
        ("annotations", json!(null)),
    ] {
        let mut request = batch();
        request[key] = value;
        assert!(run(&pkg, request).is_err(), "{key}");
    }
    for key in ["title", "artist", "album"] {
        for value in [
            json!(null),
            json!(1),
            json!("曲".repeat(86)),
            json!("a\nb"),
            json!("test\u{202e}"),
            json!("https://example.com"),
            json!("/Users/name/file"),
            json!("D:\\folder\\file"),
        ] {
            let mut request = batch();
            request["tracks"][0][key] = value;
            assert!(run(&pkg, request).is_err());
        }
    }
}

#[test]
fn output_accepts_only_explicit_nulls_or_exact_labels_and_never_coerces_js() {
    for output in [
        "null",
        "[]",
        "{}",
        "{labels:null}",
        "{labels:['明亮']}",
        "{labels:['明亮',null,null]}",
        "{labels:['明亮 ',null]}",
        "{labels:['快速',null]}",
        "{labels:[1,null]}",
        "{labels:[undefined,null]}",
        "{labels:[,null]}",
        "{labels:[NaN,null]}",
        "{labels:[()=>0,null]}",
        "{labels:[Symbol('x'),null]}",
        "{labels:[new String('明亮'),null]}",
        "{labels:Array(4294967295)}",
        "{labels:[null,null],extra:undefined}",
        "{labels:Object.assign([null,null],{url:'PRIVATE'})}",
        "{labels:[null,null],toJSON(){return {labels:[null,null]}}}",
        "{labels:[null,null],prompt:'PRIVATE'}",
        "{labels:[r.tracks[0].title,null]}",
        "Promise.resolve({labels:[null,null]})",
    ] {
        let error = run(&script(output), batch()).unwrap_err();
        assert!(!error.contains("PRIVATE"));
    }
}
