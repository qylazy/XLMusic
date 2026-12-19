//! Offline verification for the GitHub Releases update channel.

use std::io::{self, Read};

use base64::prelude::*;
use ed25519_dalek::{Signature, VerifyingKey};
use semver::Version;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

pub const MAX_MANIFEST_BYTES: usize = 256 * 1024;

/// Shared wire format for the app and the CI signing example.
pub mod protocol {
    use super::*;

    #[derive(Serialize, Deserialize)]
    #[serde(deny_unknown_fields)]
    pub struct Envelope {
        pub payload: String,
        pub signature: String,
    }

    #[derive(Serialize, Deserialize)]
    #[serde(deny_unknown_fields)]
    pub struct ReleaseData<A> {
        pub repo: String,
        pub version: String,
        pub notes: String,
        pub assets: Vec<A>,
    }

    // Preserve inference for legacy callers, including empty asset lists.
    pub type Release = ReleaseData<Asset>;
    pub type ExtendedRelease = ReleaseData<ReleaseAsset>;

    #[derive(Serialize, Deserialize)]
    #[serde(deny_unknown_fields)]
    pub struct Asset {
        pub target: String,
        pub name: String,
        pub sha256: String,
        pub signature: String,
    }

    /// Wire extension kept separate so existing Asset literals still work.
    #[derive(Clone, Serialize, Deserialize)]
    #[serde(deny_unknown_fields)]
    pub struct ReleaseAsset {
        pub target: String,
        pub name: String,
        pub sha256: String,
        pub signature: String,
        #[serde(
            default,
            skip_serializing_if = "Option::is_none",
            deserialize_with = "present"
        )]
        pub sparkle: Option<Sparkle>,
    }

    #[derive(Clone, Debug, Serialize, Deserialize)]
    #[serde(deny_unknown_fields)]
    pub struct Sparkle {
        #[serde(deserialize_with = "positive")]
        pub build: u64,
        #[serde(deserialize_with = "positive")]
        pub length: u64,
        pub signature: String,
    }

    fn positive<'de, D: serde::Deserializer<'de>>(de: D) -> Result<u64, D::Error> {
        let value = u64::deserialize(de)?;
        if (1..=i64::MAX as u64).contains(&value) {
            Ok(value)
        } else {
            Err(serde::de::Error::custom(
                "expected a positive platform integer",
            ))
        }
    }

    fn present<'de, D: serde::Deserializer<'de>>(de: D) -> Result<Option<Sparkle>, D::Error> {
        Sparkle::deserialize(de).map(Some)
    }

    pub fn manifest_message(payload: &str) -> String {
        format!("XLMusic/manifest/v1\n{payload}")
    }

    pub fn package_message(sha256: &str) -> String {
        format!("XLMusic/package/v1\n{sha256}")
    }

    pub fn sha256(mut reader: impl Read) -> io::Result<String> {
        let mut hash = Sha256::new();
        let mut buffer = [0; 32 * 1024];
        loop {
            match reader.read(&mut buffer) {
                Ok(0) => return Ok(hex::encode(hash.finalize())),
                Ok(n) => hash.update(&buffer[..n]),
                Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
                Err(error) => return Err(error),
            }
        }
    }
}

use protocol::{Envelope, ExtendedRelease, Sparkle, manifest_message, package_message, sha256};

#[derive(Clone, Debug, Serialize)]
pub struct Update {
    pub version: String,
    pub notes: String,
    pub url: String,
    pub sha256: String,
    #[serde(skip)]
    key: VerifyingKey,
    #[serde(skip)]
    signature: Signature,
    #[serde(skip)]
    sparkle: Option<Sparkle>,
}

impl Update {
    pub fn sparkle(&self) -> Option<&Sparkle> {
        self.sparkle.as_ref()
    }

    /// Verify bytes from a downloaded file before passing it to an installer.
    pub fn verify_package(&self, reader: impl Read) -> Result<(), String> {
        // Sparkle uses ordinary Ed25519 over the complete archive, not the
        // digest message. Bound the read using the authenticated file length.
        let digest = if let Some(info) = &self.sparkle {
            let mut bytes = Vec::new();
            reader
                .take(info.length + 1)
                .read_to_end(&mut bytes)
                .map_err(|e| format!("无法读取安装包（{e}）"))?;
            if bytes.len() as u64 != info.length {
                return Err("Sparkle 安装包长度不符".into());
            }
            self.key
                .verify_strict(&bytes, &signature(&info.signature)?)
                .map_err(|_| "Sparkle 安装包签名无效")?;
            sha256(bytes.as_slice())
        } else {
            sha256(reader)
        }
        .map_err(|e| format!("无法读取安装包（{e}）"))?;
        if digest != self.sha256 {
            return Err("安装包 SHA-256 校验失败".into());
        }
        self.key
            .verify_strict(package_message(&digest).as_bytes(), &self.signature)
            .map_err(|_| "安装包签名无效".into())
    }
}

fn safe_segment(value: &str) -> bool {
    !value.is_empty()
        && value.len() <= 255
        && !value.starts_with('.')
        && !value.ends_with('.')
        && value
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"-._".contains(&b))
}

/// The repo and trust anchor must come from app configuration.
pub fn manifest_url(repo: &str) -> Result<String, String> {
    if !repo
        .split_once('/')
        .is_some_and(|(owner, name)| safe_segment(owner) && safe_segment(name))
    {
        return Err("GitHub 仓库应为 owner/name".into());
    }
    Ok(format!(
        "https://github.com/{repo}/releases/latest/download/xlmusic-update.json"
    ))
}

fn signature(encoded: &str) -> Result<Signature, String> {
    BASE64_STANDARD
        .decode(encoded)
        .ok()
        .and_then(|bytes| Signature::from_slice(&bytes).ok())
        .ok_or_else(|| "无效的 Ed25519 签名格式".into())
}

/// Returns None only for an authenticated release no newer than this installation.
pub fn check(
    manifest: &str,
    public_key: &str,
    current: &str,
    target: &str,
    repo: &str,
) -> Result<Option<Update>, String> {
    manifest_url(repo)?;
    if manifest.len() > MAX_MANIFEST_BYTES {
        return Err("更新清单超过 256 KiB".into());
    }
    let key = BASE64_STANDARD
        .decode(public_key)
        .ok()
        .and_then(|bytes| <[u8; 32]>::try_from(bytes).ok())
        .and_then(|bytes| VerifyingKey::from_bytes(&bytes).ok())
        .ok_or("无效的 Ed25519 更新公钥")?;
    let envelope: Envelope = serde_json::from_str(manifest).map_err(|_| "更新清单格式错误")?;
    key.verify_strict(
        manifest_message(&envelope.payload).as_bytes(),
        &signature(&envelope.signature)?,
    )
    .map_err(|_| "更新清单签名无效")?;
    let release: ExtendedRelease =
        serde_json::from_str(&envelope.payload).map_err(|_| "更新内容格式错误")?;
    if release.repo != repo {
        return Err("更新来源与配置的仓库不符".into());
    }
    let version = Version::parse(&release.version).map_err(|_| "发布版本号无效")?;
    let installed = Version::parse(current).map_err(|_| "当前版本号无效")?;
    if !version.cmp_precedence(&installed).is_gt() {
        return Ok(None);
    }
    let mut assets = release.assets.into_iter().filter(|a| a.target == target);
    let asset = assets.next().ok_or("此版本未提供当前平台的安装包")?;
    if assets.next().is_some() || !safe_segment(&asset.name) || !safe_segment(target) {
        return Err("安装包名称无效或目标平台重复".into());
    }
    if asset.sha256.len() != 64
        || !asset
            .sha256
            .bytes()
            .all(|b| b.is_ascii_digit() || matches!(b, b'a'..=b'f'))
    {
        return Err("安装包 SHA-256 格式无效".into());
    }
    if let Some(info) = &asset.sparkle {
        signature(&info.signature)?;
    }
    let signature = signature(&asset.signature)?;
    key.verify_strict(package_message(&asset.sha256).as_bytes(), &signature)
        .map_err(|_| "安装包签名无效")?;
    Ok(Some(Update {
        version: release.version,
        notes: release.notes,
        url: format!(
            "https://github.com/{repo}/releases/download/v{version}/{}",
            asset.name
        ),
        sha256: asset.sha256,
        key,
        signature,
        sparkle: asset.sparkle,
    }))
}
