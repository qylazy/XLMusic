use base64::prelude::*;
use ed25519_dalek::{Signer, SigningKey};
use serde_json::{Value, json};
use xl_plugin_runtime::{PluginInfo, catalog, inspect, resolve, resolve_track};

const PNG: &str = "iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAFklEQVR4nGMwimoiCTGMahjVMHw1AAA7Qw4QEiEMjAAAAABJRU5ErkJggg==";
const EMPTY: &str = "() => ({items:[]})";

fn platform(permissions: &[&str], code: &str) -> Value {
    let network = permissions
        .iter()
        .any(|p| matches!(*p, "artwork.fetch" | "catalog.fetch" | "audio.resolve"));
    json!({
        "manifest": {
            "id":"org.example.radio", "name":"城市电台", "apiVersion":2, "version":"1.0.0",
            "permissions":permissions,
            "hosts": if network { vec!["radio.example.org"] } else { vec![] },
            "platform":{"badge":"FM1", "color":"#07A8cf"}
        },
        "code":code,
    })
}

fn playlists(code: &str) -> Value {
    platform(&["library.playlists"], code)
}

fn ui(items: Value) -> Value {
    let mut pkg = platform(&["ui.extend"], "");
    pkg["manifest"].as_object_mut().unwrap().remove("platform");
    pkg["manifest"]["contributes"] = items;
    pkg
}

fn inspect_ok(package: &Value) -> bool {
    inspect(&package.to_string()).is_ok()
}

fn run(package: &Value, mut request: Value) -> Result<Value, String> {
    let fields = request.as_object_mut().unwrap();
    fields.entry("offset").or_insert(json!(0));
    fields.entry("limit").or_insert(json!(20));
    catalog(
        &package.to_string(),
        &serde_json::from_value(request).map_err(|_| "invalid query")?,
    )
}

fn read(package: &Value) -> Result<Value, String> {
    run(package, json!({"operation":"playlists"}))
}

#[test]
fn manifest_requires_an_exact_capability_set_and_named_fields() {
    let mut package = playlists("(() => { throw 'not executed' })()");
    assert!(inspect_ok(&package));
    let info = serde_json::to_value(inspect(&package.to_string()).unwrap()).unwrap();
    assert_eq!(info["platform"], package["manifest"]["platform"]);
    assert!(info.get("contributes").is_none());
    for (key, value) in [
        ("apiVersion", json!(1)),
        ("platform", json!(null)),
        ("platform", json!(["FM", "#0055DD"])),
        ("hosts", json!(["radio.example.org"])),
        ("qualities", json!(["standard"])),
        ("permissions", json!([])),
        ("permissions", json!(["library.foo"])),
        (
            "permissions",
            json!(["library.playlists", "library.playlists"]),
        ),
        (
            "permissions",
            json!(["library.playlists", "search.artists"]),
        ),
        ("permissions", json!(["library.playlists", "ui.extend"])),
        ("permissions", json!(["library.playlists", "track.actions"])),
        ("permissions", json!(["library.playlists", "catalog.fetch"])),
        ("permissions", json!(["library.playlists", "audio.resolve"])),
        ("contributes", json!([])),
    ] {
        let mut bad = package.clone();
        bad["manifest"][key] = value;
        assert!(!inspect_ok(&bad), "{bad}");
    }
    for permissions in [
        vec!["audio.resolve"],
        vec!["catalog.fetch", "artwork.fetch"],
        vec!["search.artists"],
        vec!["library.playlists", "filesystem.read"],
    ] {
        assert!(!inspect_ok(&platform(&permissions, EMPTY)));
    }
    for (field, value) in [
        ("badge", json!("FM 2")),
        ("badge", json!("fm")),
        ("badge", json!("铃")),
        ("badge", json!("")),
        ("color", json!("FFFFFF")),
        ("color", json!("#12345X")),
        ("color", json!("#ff112233")),
        ("button", json!(true)),
        ("actions", json!([])),
        ("actions", json!([{"id":"more","title":"下一页"}])),
    ] {
        let mut bad = package.clone();
        bad["manifest"]["platform"][field] = value;
        assert!(!inspect_ok(&bad), "{bad}");
    }
    let raw = package
        .to_string()
        .replace(r#""badge":"FM1""#, r#""badge":"FM1","badge":"B""#);
    assert!(inspect(&raw).is_err());
    package["manifest"]
        .as_object_mut()
        .unwrap()
        .remove("platform");
    assert!(!inspect_ok(&package));
}

#[test]
fn optional_png_is_static_square_and_bounded() {
    let mut package = playlists(EMPTY);
    package["manifest"]["platform"]["iconPng"] = json!(PNG);
    assert!(inspect_ok(&package));
    let bytes = BASE64_STANDARD.decode(PNG).unwrap();
    let mut non_square = bytes.clone();
    non_square[19] = 24;
    let mut too_small = bytes.clone();
    too_small[19] = 12;
    too_small[23] = 12;
    let mut animated = bytes.clone();
    animated.splice(33..33, *b"\0\0\0\0acTL\0\0\0\0");
    for image in [
        "!".to_string(),
        BASE64_STANDARD.encode(bytes[..48].as_ref()),
        BASE64_STANDARD.encode(non_square),
        BASE64_STANDARD.encode(too_small),
        BASE64_STANDARD.encode(animated),
        BASE64_STANDARD.encode(vec![0u8; 12 * 1024 + 1]),
    ] {
        package["manifest"]["platform"]["iconPng"] = json!(image);
        assert!(!inspect_ok(&package));
    }
}

#[test]
fn signed_packages_bind_code_permissions_and_badge() {
    let source = playlists(EMPTY);
    let payload = source.to_string();
    let key = SigningKey::from_bytes(&[42; 32]);
    let signature = key.sign(format!("XLMusic/source-plugin/v1\n{payload}").as_bytes());
    let mut signed = json!({
        "payload": payload,
        "signature": {
            "publicKey": BASE64_STANDARD.encode(key.verifying_key().as_bytes()),
            "value": BASE64_STANDARD.encode(signature.to_bytes()),
        }
    });
    assert!(inspect_ok(&signed));
    assert_eq!(read(&signed).unwrap(), json!({"items":[]}));
    for altered in [
        payload.replace("FM1", "FM2"),
        payload.replace("playlists", "favorites"),
        format!("{payload} "),
    ] {
        signed["payload"] = json!(altered);
        assert_eq!(read(&signed).unwrap_err(), "音源发布者签名无效");
    }
}

#[test]
fn ui_only_packages_can_neither_execute_code_nor_read_a_library() {
    let edits = json!([
        {"slot":"navigation","id":"albums","op":"add","label":"专辑","command":"open.albums","icon":"album","position":0},
        {"slot":"navigation","id":"history","op":"remove"},
        {"slot":"playlistTabs","id":"playlists","op":"modify","label":"我的歌单","icon":"heart"},
        {"slot":"trackMenu","id":"find","op":"add","label":"搜歌手","command":"search.artist","icon":"search"},
        {"slot":"trackMenu","id":"moveDown","op":"modify","position":31},
    ]);
    let mut package = ui(edits.clone());
    let info = serde_json::to_value(inspect(&package.to_string()).unwrap()).unwrap();
    assert_eq!(info["contributes"], edits);
    assert!(info.get("platform").is_none());
    assert!(read(&package).is_err());
    assert!(resolve(&package.to_string(), "track", "", "high").is_err());
    for (key, value) in [
        ("permissions", json!(["ui.extend", "library.playlists"])),
        ("permissions", json!([])),
        ("hosts", json!(["radio.example.org"])),
        ("qualities", json!(["high"])),
        ("contributes", json!(null)),
    ] {
        let mut bad = package.clone();
        bad["manifest"][key] = value;
        assert!(!inspect_ok(&bad), "{bad}");
    }
    for code in [" ", EMPTY] {
        package["code"] = json!(code);
        assert!(!inspect_ok(&package));
    }
}

#[test]
fn ui_guards_core_features_restricted_commands_and_operation_shapes() {
    let add = json!({"slot":"navigation","op":"add","id":"album","label":"专辑","command":"open.albums","icon":"album"});
    for item in [
        json!({"slot":"navigation","op":"remove","id":"settings"}),
        json!({"slot":"navigation","op":"remove","id":"plugins"}),
        json!({"slot":"other","op":"remove","id":"history"}),
        json!({"slot":"navigation","op":"remove","id":"history","label":"x"}),
        json!({"slot":"navigation","op":"remove","id":"history","position":null}),
        json!({"slot":"trackMenu","op":"remove","id":"history"}),
        json!({"slot":"trackMenu","op":"remove","id":"moveUp","icon":"heart"}),
        json!({"slot":"trackMenu","op":"modify","id":"moveDown"}),
        json!({"slot":"playlistTabs","op":"modify","id":"local","label":"x","command":"open.queue"}),
        json!({"slot":"playlistTabs","op":"add","id":"extra","label":"x","icon":"music","command":"open.queue"}),
        json!({"slot":"trackMenu","op":"modify","id":"playNext","position":32}),
        json!({"slot":"trackMenu","op":"modify","id":"playNext","position":-1}),
        json!({"slot":"trackMenu","op":"add","id":"extra","label":"x","icon":"music","command":"open.queue"}),
        json!(["navigation", "remove", "history"]),
    ] {
        assert!(!inspect_ok(&ui(json!([item]))), "{item}");
    }
    for (field, value) in [
        ("op", "delete"),
        ("id", "history"),
        ("id", "unsafe/name"),
        ("id", "UPPER"),
        ("icon", "unsafe"),
        ("label", "\u{202e}hidden"),
        ("label", "12345678901234567"),
        ("command", "search.album"),
        ("command", "open.platformFavorites"),
        ("command", "open.platformPlaylists"),
        ("command", "open.url"),
    ] {
        let mut entry = add.clone();
        entry[field] = json!(value);
        assert!(!inspect_ok(&ui(json!([entry]))), "{entry}");
    }
    for field in ["label", "icon", "command"] {
        let mut entry = add.clone();
        entry.as_object_mut().unwrap().remove(field);
        assert!(!inspect_ok(&ui(json!([entry]))));
    }
    assert!(!inspect_ok(&ui(json!([]))));
    assert!(!inspect_ok(&ui(json!([add, add]))));
    let mut entries = (0..17)
        .map(|i| {
            let mut entry = add.clone();
            entry["id"] = json!(format!("item{i}"));
            entry
        })
        .collect::<Vec<_>>();
    assert!(!inspect_ok(&ui(json!(entries))));
    entries.pop();
    assert!(inspect_ok(&ui(json!(entries))));
    let mut pkg = platform(&["ui.extend", "library.playlists"], EMPTY);
    let mut entry = add.clone();
    entry["command"] = json!("open.platformPlaylists");
    pkg["manifest"]["contributes"] = json!([entry]);
    assert!(inspect_ok(&pkg));
    pkg["manifest"]["contributes"][0]["command"] = json!("open.platformFavorites");
    assert!(!inspect_ok(&pkg));
}

#[test]
fn operations_enforce_section_scopes_shapes_and_action_ids() {
    let mut pkg = platform(
        &[
            "library.playlists",
            "library.daily",
            "library.favorites",
            "library.recommendations",
            "search.tracks",
            "search.artists",
            "track.actions",
        ],
        r#"(q) => {
        if (q.package || q.action || q.hosts || q.code || q.permissions) throw 'extra data';
        return {items: [{id:q.operation, name:q.actionId || q.query || q.section || q.operation}]};
    }"#,
    );
    let actions = json!([{"id":"similar","title":"相似歌曲"}]);
    pkg["manifest"]["platform"]["actions"] = actions.clone();
    let installed = inspect(&pkg.to_string()).unwrap();
    let info: PluginInfo =
        serde_json::from_value(serde_json::to_value(&installed).unwrap()).unwrap();
    assert_eq!(info, installed);
    for query in [
        json!({"operation":"playlists"}),
        json!({"operation":"daily"}),
        json!({"operation":"favorites"}),
        json!({"operation":"recommendations"}),
        json!({"operation":"tracks","section":"playlists","playlistId":"p0"}),
        json!({"operation":"tracks","section":"recommendations","playlistId":"p1"}),
        json!({"operation":"search","query":"曲名"}),
        json!({"operation":"artists","query":"乐队"}),
        json!({"operation":"action","actionId":"similar","trackId":"x"}),
    ] {
        let value = run(&pkg, query.clone()).unwrap();
        assert_eq!(value["items"][0]["id"], query["operation"]);
    }
    for invalid in [
        json!({"operation":"resolve"}),
        json!({"operation":"action","actionId":"other","trackId":"x"}),
        json!({"operation":"action","actionId":"similar","trackId":" "}),
        json!({"operation":"action","trackId":"x"}),
        json!({"operation":"tracks","section":"daily","playlistId":"p0"}),
        json!({"operation":"tracks","playlistId":"p0"}),
        json!({"operation":"tracks","section":"playlists","playlistId":"a".repeat(257)}),
        json!({"operation":"playlists","query":"q"}),
        json!({"operation":"favorites","response":"{}"}),
        json!({"operation":"artists","query":""}),
        json!({"operation":"search","query":"\u{202e}x"}),
        json!({"operation":"search","query":"x".repeat(1025)}),
        json!({"operation":"daily","offset":10001}),
        json!({"operation":"daily","limit":51}),
        json!({"operation":"daily","limit":0}),
        json!({"operation":"daily","trackId":null}),
    ] {
        assert!(run(&pkg, invalid.clone()).is_err(), "{invalid}");
    }
    for query in [
        json!({"operation":"tracks","section":"recommendations","playlistId":"p0"}),
        json!({"operation":"favorites"}),
        json!({"operation":"daily"}),
        json!({"operation":"search","query":"x"}),
    ] {
        assert!(run(&playlists(EMPTY), query).is_err());
    }
    for bad in [
        json!([]),
        json!([["x", "标题"]]),
        json!([{"id":"X","title":"标题"}]),
        json!([{"id":"x","title":"标题"},{"id":"x","title":"标题2"}]),
        json!([{"id":"x","title":"标题"},{"id":"y","title":"标题"}]),
        json!([{"id":"x","title":"\n"}]),
        json!([{"id":"x","title":"x"},{"id":"y","title":"y"},{"id":"z","title":"z"},{"id":"w","title":"w"},{"id":"v","title":"v"}]),
    ] {
        pkg["manifest"]["platform"]["actions"] = bad.clone();
        assert!(!inspect_ok(&pkg), "{bad}");
    }
}

#[test]
fn host_network_continuations_are_bounded_and_cannot_chain() {
    let code = r#"(q) => {
        if (q.response === undefined) return {url:'https://radio.example.org/歌单'};
        return {items:JSON.parse(q.response).data,nextOffset: q.offset + 1,personalized:true};
    }"#;
    let pkg = platform(&["library.playlists", "catalog.fetch"], code);
    assert_eq!(
        read(&pkg).unwrap()["url"],
        "https://radio.example.org/%E6%AD%8C%E5%8D%95"
    );
    let metadata =
        json!({"id":"p", "name":"歌单", "subtitle":"歌手","album":"专辑","durationMs":1000});
    let response = json!({"data":[metadata]}).to_string();
    let query = json!({"operation":"playlists","offset":4,"response":response});
    assert_eq!(
        run(&pkg, query.clone()).unwrap(),
        json!({"items":[metadata],"nextOffset":5,"personalized":true})
    );
    assert!(read(&playlists(code)).is_err());
    let again = platform(
        &["library.playlists", "catalog.fetch"],
        "() => ({url:'https://radio.example.org/a'})",
    );
    assert!(run(&again, query).is_err());
    for response in ["not json".to_string(), " ".repeat(256 * 1024) + "{}"] {
        assert!(run(&pkg, json!({"operation":"playlists","response":response})).is_err());
    }
    for url in [
        "http://radio.example.org/",
        "https://other.example.org/",
        "https://radio.example.org:443/",
        "file:///x",
    ] {
        assert!(
            read(&platform(
                &["library.playlists", "catalog.fetch"],
                &format!("() => ({{url:'{url}'}})")
            ))
            .is_err()
        );
    }
}

#[test]
fn result_shapes_cursor_limits_and_cover_permissions_are_checked() {
    let valid = r#"()=>({items:[{id:'item',name:'name',coverUrl:'https://radio.example.org/cover'}],nextOffset:null})"#;
    assert_eq!(
        read(&platform(&["library.playlists", "artwork.fetch"], valid)).unwrap()["items"][0]["coverUrl"],
        "https://radio.example.org/cover"
    );
    assert!(read(&platform(&["library.playlists", "catalog.fetch"], valid)).is_err());
    for invalid in [
        "null",
        "'private text'",
        "[[]]",
        "{items:[] ,url:'https://radio.example.org/x'}",
        "{items:[{id:'',name:'empty'}]}",
        "{items:[{id:'a'.repeat(257),name:'ok'}]}",
        "{items:[{id:'a',name:' '}]}",
        "{items:[{id:'a',name:'歌'.repeat(171)}]}",
        "{items:[{id:'a',name:'ok',subtitle:'\\u202e'}]}",
        "{items:[{id:'a',name:'ok',album:null}]}",
        "{items:[{id:'a',name:'ok',durationMs:2147483648}]}",
        "{items:[{id:'a',name:'ok',durationMs:-1}]}",
        "{items:[{id:'a',name:'ok',coverUrl:'https://other.example.org/x'}]}",
        "{items:[{id:'a',name:'ok',coverUrl:'https://radio.example.org/'+'a'.repeat(2048)}]}",
        "{items:[{id:'a',name:'ok',path:'/private/file'}]}",
        "{items:[['a','ok']]}",
        "{items:Array(21).fill({id:'a',name:'ok'})}",
        "{items:[],nextOffset:0}",
        "{items:[],nextOffset:10001}",
        "{items:[],personalized:1}",
        "{items:[],other:'x'.repeat(128*1024)}",
    ] {
        let pkg = platform(
            &["library.playlists", "artwork.fetch"],
            &format!("()=>({invalid})"),
        );
        assert!(read(&pkg).is_err(), "{invalid}");
    }
}

#[test]
fn platform_audio_is_independent_and_legacy_operation_stays_absent() {
    let code = "(r)=>'https://radio.example.org/'+r.operation+'/'+r.quality+'/'+r.trackId";
    let mut pkg = platform(&["library.playlists", "audio.resolve"], code);
    assert_eq!(
        resolve_track(&pkg.to_string(), "标题", "歌手", "high", Some("id")).unwrap(),
        "https://radio.example.org/resolve/high/id"
    );
    pkg["manifest"]["apiVersion"] = json!(1);
    pkg["manifest"]["permissions"] = json!(["audio.resolve"]);
    pkg["manifest"].as_object_mut().unwrap().remove("platform");
    assert_eq!(
        resolve_track(&pkg.to_string(), "标题", "歌手", "high", Some("id")).unwrap(),
        "https://radio.example.org/undefined/high/id"
    );
    assert!(read(&pkg).is_err());
    assert!(
        resolve(
            &platform(&["library.playlists", "artwork.fetch"], code).to_string(),
            "标题",
            "",
            "high"
        )
        .is_err()
    );
}

#[test]
fn catalog_runs_with_no_io_no_ambient_state_and_a_hard_result_type() {
    let pkg = playlists(
        r#"() => {
      if (['fetch','process','require','XMLHttpRequest','setTimeout','console','alreadyRan'].some(k => k in globalThis)) throw 0;
      globalThis.alreadyRan = true;
      return {items:[]};
    }"#,
    );
    for _ in 0..2 {
        assert_eq!(read(&pkg).unwrap(), json!({"items":[]}));
    }
    for code in [
        "async () => ({items:[]})",
        "() => { throw new Error('PRIVATE') }",
        "() => ({ get items() { throw Error('PRIVATE') } })",
        "() => ({ get items() { while(true) {} } })",
        "() => { const v = {}; v.items = [v]; return v; }",
        "() => ({items:[{id:'x',name:'x'.repeat(16*1024*1024)}]})",
    ] {
        assert!(!read(&playlists(code)).unwrap_err().contains("PRIVATE"));
    }
}
