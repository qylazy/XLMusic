//! Build first, then provide the protected key over stdin in the release job.

use base64::prelude::*;
use ed25519_dalek::{Signer, SigningKey};
use std::{
    env,
    error::Error,
    fs,
    io::{self, Read},
    path::Path,
};
use xl_updater::{
    MAX_MANIFEST_BYTES, check,
    protocol::{
        Envelope, ExtendedRelease, ReleaseAsset, Sparkle, manifest_message, package_message, sha256,
    },
};
use zeroize::Zeroizing;

type Result<T> = std::result::Result<T, Box<dyn Error>>;

fn read_key() -> Result<SigningKey> {
    let mut encoded = Zeroizing::new(String::with_capacity(256));
    io::stdin().take(256).read_to_string(&mut encoded)?;
    let mut seed = Zeroizing::new([0u8; 32]);
    if encoded.len() == 256 || BASE64_STANDARD.decode_slice(encoded.trim(), &mut *seed)? != 32 {
        return Err("签名种子应为 32 字节".into());
    }
    Ok(SigningKey::from_bytes(&seed))
}

// Verify an existing distribution directory with the public key only.
// Never use an asset name as a path before authenticating that target.
fn verify(repo: &str, path: &Path) -> Result<()> {
    let public = env::var("XL_RELEASE_PUBLIC_KEY")?;
    let mut manifest = String::new();
    fs::File::open(path)?
        .take(MAX_MANIFEST_BYTES as u64 + 1)
        .read_to_string(&mut manifest)?;
    if manifest.len() > MAX_MANIFEST_BYTES {
        return Err("更新清单超过 256 KiB".into());
    }
    let envelope: Envelope = serde_json::from_str(&manifest)?;
    let release: ExtendedRelease = serde_json::from_str(&envelope.payload)?;
    let root = path.parent().ok_or("缺少发布目录")?;
    if release.assets.is_empty() {
        return Err("缺少安装包".into());
    }
    for item in &release.assets {
        let update =
            check(&manifest, &public, "0.0.0-0", &item.target, repo)?.ok_or("发布版本无效")?;
        let file = root.join(&item.name);
        if !file.symlink_metadata()?.is_file() {
            return Err("安装包必须是普通文件".into());
        }
        update.verify_package(fs::File::open(file)?)?;
    }
    print!("{}", envelope.payload);
    Ok(())
}

fn main() -> Result<()> {
    let mut args = env::args().skip(1);
    let repo = args.next().ok_or("缺少 owner/repo")?;
    if repo == "--public-key" && args.len() == 0 {
        let key = read_key()?;
        let probe = b"XLMusic/release-key-check/v1";
        key.verify_strict(probe, &key.sign(probe))?;
        println!("{}", BASE64_STANDARD.encode(key.verifying_key().as_bytes()));
        return Ok(());
    }
    if repo == "--verify" && args.len() == 2 {
        return verify(&args.next().unwrap(), Path::new(&args.next().unwrap()));
    }
    let version = args.next().ok_or("缺少 SemVer 版本号")?;
    let notes = fs::read_to_string(args.next().ok_or("缺少公告文件路径")?)?;
    let build = env::var_os("XL_RELEASE_BUILD")
        .map(|s| {
            s.to_str()
                .and_then(|v| v.parse::<u64>().ok())
                .filter(|v| (1..=i64::MAX as u64).contains(v))
                .ok_or("XL_RELEASE_BUILD 应为正整数")
        })
        .transpose()?;
    let key = read_key()?;
    let public = env::var("XL_RELEASE_PUBLIC_KEY")?;
    if BASE64_STANDARD.encode(key.verifying_key().as_bytes()) != public {
        return Err("签名密钥与应用预设的公钥不匹配".into());
    }
    let sign = |message: &[u8]| BASE64_STANDARD.encode(key.sign(message).to_bytes());

    let mut assets = Vec::<ReleaseAsset>::new();
    let mut files = Vec::new();
    for arg in args {
        let (target, file) = arg.split_once('=').ok_or("安装包参数应为 target=path")?;
        let path = Path::new(file);
        let name = path
            .file_name()
            .and_then(|s| s.to_str())
            .ok_or("文件名无效")?;
        let mac_build = build.filter(|_| matches!(target, "macos-arm64" | "macos-x64"));
        if let Some(i) = assets.iter().position(|a| a.name == name) {
            // A universal macOS ZIP is uploaded once and serves both targets.
            if mac_build.is_none() || assets[i].sparkle.is_none() || files[i] != path {
                return Err("同一 Release 的安装包文件名不能重复".into());
            }
            files.push(path.to_owned());
            assets.push(ReleaseAsset {
                target: target.into(),
                ..assets[i].clone()
            });
            continue;
        }
        let (digest, sparkle) = if let Some(build) = mac_build {
            let bytes = fs::read(path)?;
            let raw = key.sign(&bytes);
            key.verify_strict(&bytes, &raw)?;
            (
                sha256(bytes.as_slice())?,
                Some(Sparkle {
                    build,
                    length: bytes.len() as u64,
                    signature: BASE64_STANDARD.encode(raw.to_bytes()),
                }),
            )
        } else {
            (sha256(fs::File::open(path)?)?, None)
        };
        files.push(path.to_owned());
        assets.push(ReleaseAsset {
            target: target.into(),
            name: name.into(),
            signature: sign(package_message(&digest).as_bytes()),
            sha256: digest,
            sparkle,
        });
    }
    if assets.is_empty() {
        return Err("至少需要一个安装包".into());
    }
    let release = ExtendedRelease {
        repo,
        version,
        notes,
        assets,
    };
    let payload = serde_json::to_string(&release)?;
    let manifest = serde_json::to_string(&Envelope {
        signature: sign(manifest_message(&payload).as_bytes()),
        payload,
    })?;
    for asset in &release.assets {
        check(&manifest, &public, "0.0.0-0", &asset.target, &release.repo)?
            .ok_or("发布版本无效")?;
    }
    print!("{manifest}");
    Ok(())
}
