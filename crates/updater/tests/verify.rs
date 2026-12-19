use base64::prelude::*;
use ed25519_dalek::{Signer, SigningKey};
use xl_updater::{
    MAX_MANIFEST_BYTES, Update, check, manifest_url,
    protocol::{Asset, Envelope, Release, manifest_message, package_message, sha256},
};

const REPO: &str = "example/XLMusic";
const TARGET: &str = "macos-arm64";
const PACKAGE: &[u8] = b"abc";

// Deterministic, public test fixture. No production keys are needed.
fn key() -> SigningKey {
    SigningKey::from_bytes(&[42; 32])
}

fn sign(message: String) -> String {
    BASE64_STANDARD.encode(key().sign(message.as_bytes()).to_bytes())
}

fn asset(target: &str) -> Asset {
    let digest = sha256(PACKAGE).unwrap();
    Asset {
        target: target.into(),
        name: format!("XLMusic-{target}.zip"),
        signature: sign(package_message(&digest)),
        sha256: digest,
    }
}

fn release() -> Release {
    Release {
        repo: REPO.into(),
        version: "0.10.0".into(),
        notes: "改进播放\n支持“音乐”".into(),
        assets: vec![asset("linux-x64"), asset(TARGET)],
    }
}

fn manifest(release: &Release) -> String {
    let payload = serde_json::to_string(release).unwrap();
    serde_json::to_string(&Envelope {
        signature: sign(manifest_message(&payload)),
        payload,
    })
    .unwrap()
}

fn check_test(data: &str, current: &str) -> Result<Option<Update>, String> {
    let public = BASE64_STANDARD.encode(key().verifying_key().as_bytes());
    check(data, &public, current, TARGET, REPO)
}

#[test]
fn verifies_exact_release_target_and_package() {
    assert_eq!(
        manifest_url(REPO).unwrap(),
        "https://github.com/example/XLMusic/releases/latest/download/xlmusic-update.json"
    );
    let update = check_test(&manifest(&release()), "0.9.0").unwrap().unwrap();
    assert_eq!(update.notes, release().notes);
    assert_eq!(
        update.url,
        "https://github.com/example/XLMusic/releases/download/v0.10.0/XLMusic-macos-arm64.zip"
    );
    assert_eq!(
        update.sha256,
        "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    );
    update.verify_package(PACKAGE).unwrap();
    assert!(update.verify_package(&b"abd"[..]).is_err());
    let json = serde_json::to_value(update).unwrap();
    assert_eq!(json.as_object().unwrap().len(), 4);
}

#[test]
fn compares_semver_without_build_metadata_or_downgrades() {
    let data = manifest(&release());
    assert!(check_test(&data, "0.10.0-rc.2").unwrap().is_some());
    for current in ["0.10.0", "0.10.0+123", "1.0.0"] {
        assert!(check_test(&data, current).unwrap().is_none());
    }
    assert!(check_test(&data, "bad").is_err());
    let mut r = release();
    r.version = "0.10.0+456".into();
    assert!(check_test(&manifest(&r), "0.10.0+123").unwrap().is_none());
}

#[test]
fn rejects_untrusted_or_malformed_metadata_before_reading_notes() {
    let data = manifest(&release());
    assert!(check_test(&data.replace("改进", "篡改"), "0.1.0").is_err());
    let wrong_key = SigningKey::from_bytes(&[99; 32]);
    let public = BASE64_STANDARD.encode(wrong_key.verifying_key().as_bytes());
    assert!(check(&data, &public, "0.1.0", TARGET, REPO).is_err());
    assert!(check(&data, "", "0.1.0", TARGET, REPO).is_err());
    assert!(check_test("{}", "0.1.0").is_err());
    assert!(check_test(&" ".repeat(MAX_MANIFEST_BYTES + 1), "0.1.0").is_err());
    let mut r = release();
    r.repo = "other/XLMusic".into();
    assert!(check_test(&manifest(&r), "0.1.0").is_err());
}

#[test]
fn rejects_ambiguous_or_unsafe_assets_even_when_signed() {
    for repo in [
        "owner",
        "user/..",
        "../project",
        "user/project/other",
        "user/repo?file",
    ] {
        assert!(manifest_url(repo).is_err());
    }
    let mut r = release();
    r.assets.pop();
    assert!(check_test(&manifest(&r), "0.1.0").is_err());
    r.assets.extend([asset(TARGET), asset(TARGET)]);
    assert!(check_test(&manifest(&r), "0.1.0").is_err());
    r.assets.pop();
    for name in [
        "..",
        "bad%2fescaped",
        "../escape",
        "evil?query",
        "https://evil.test",
    ] {
        r.assets[1].name = name.into();
        assert!(check_test(&manifest(&r), "0.1.0").is_err());
    }
}

#[test]
fn package_signature_is_independent_from_the_manifest_signature() {
    let mut r = release();
    r.assets[1].sha256 = sha256(&b"other"[..]).unwrap();
    assert!(check_test(&manifest(&r), "0.1.0").is_err());
    let mut update = check_test(&manifest(&release()), "0.1.0").unwrap().unwrap();
    update.sha256.clone_from(&r.assets[1].sha256);
    assert!(update.verify_package(&b"other"[..]).is_err());
}

fn signed_json(value: serde_json::Value) -> String {
    let payload = value.to_string();
    serde_json::to_string(&Envelope {
        signature: sign(manifest_message(&payload)),
        payload,
    })
    .unwrap()
}

fn sparkle_release() -> serde_json::Value {
    let mut value = serde_json::to_value(release()).unwrap();
    value["assets"][1]["sparkle"] = serde_json::json!({
        "build": 17, "length": PACKAGE.len(),
        "signature": BASE64_STANDARD.encode(key().sign(PACKAGE).to_bytes())
    });
    value
}

#[test]
fn sparkle_checks_raw_zip_bytes_and_retains_legacy_update_shape() {
    let manifest = signed_json(sparkle_release());
    let update = check_test(&manifest, "0.9.0").unwrap().unwrap();
    let sparkle = update.sparkle().unwrap();
    assert_eq!((sparkle.build, sparkle.length), (17, 3));
    update.verify_package(PACKAGE).unwrap();
    for other in [b"xy".as_slice(), b"xyza", b"xyz"] {
        assert!(update.verify_package(other).is_err());
    }
    assert_eq!(
        serde_json::to_value(&update)
            .unwrap()
            .as_object()
            .unwrap()
            .len(),
        4
    );
    assert!(
        check_test(
            &manifest.replace(r#"\"build\":17"#, r#"\"build\":18"#),
            "0.1.0"
        )
        .is_err()
    );
    let old = check_test(
        &signed_json(serde_json::to_value(release()).unwrap()),
        "0.9.0",
    )
    .unwrap()
    .unwrap();
    assert!(old.sparkle().is_none());
}

#[test]
fn signed_but_malformed_sparkle_fields_and_unknown_asset_fields_fail() {
    for (field, bad) in [
        ("build", serde_json::json!(0)),
        ("build", serde_json::json!(-1)),
        ("build", serde_json::json!("17")),
        ("length", serde_json::json!(0)),
        ("length", serde_json::json!(2.5)),
        ("length", serde_json::json!(u64::MAX)),
        ("signature", serde_json::json!("not a signature")),
        (
            "signature",
            serde_json::json!(BASE64_STANDARD.encode([0; 63])),
        ),
        ("extra", serde_json::json!(false)),
    ] {
        let mut data = sparkle_release();
        data["assets"][1]["sparkle"][field] = bad;
        assert!(check_test(&signed_json(data), "0.1.0").is_err(), "{field}");
    }
    for field in ["sparkle", "untrusted_url"] {
        let mut data = sparkle_release();
        data["assets"][1][field] = serde_json::Value::Null;
        assert!(check_test(&signed_json(data), "0.1.0").is_err(), "{field}");
    }
}

#[test]
fn a_signed_archive_length_or_a_digest_signature_cannot_substitute_for_the_raw_signature() {
    for (field, value) in [
        ("length", serde_json::json!(4)),
        ("signature", serde_json::json!(asset(TARGET).signature)),
    ] {
        let mut data = sparkle_release();
        data["assets"][1]["sparkle"][field] = value;
        let update = check_test(&signed_json(data), "0.9.0").unwrap().unwrap();
        assert!(update.verify_package(PACKAGE).is_err());
    }
}
