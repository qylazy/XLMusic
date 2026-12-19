use base64::prelude::*;
use ed25519_dalek::{Signature, VerifyingKey};
use serde::Deserialize;
use serde_json::value::RawValue;

use super::object;

const DOMAIN: &str = "XLMusic/source-plugin/v1\n";

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Envelope<'a> {
    payload: String,
    #[serde(borrow)]
    signature: &'a RawValue,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
struct PublisherSignature {
    public_key: String,
    value: String,
}

pub(super) fn verify(package: &str) -> Result<(String, String), String> {
    const INVALID: &str = "音源发布者签名无效";
    let envelope: Envelope = object(package).map_err(|_| INVALID)?;
    let signature: PublisherSignature = object(envelope.signature.get()).map_err(|_| INVALID)?;
    let key_bytes: [u8; 32] = BASE64_STANDARD
        .decode(&signature.public_key)
        .map_err(|_| INVALID)?
        .try_into()
        .map_err(|_| INVALID)?;
    let key = VerifyingKey::from_bytes(&key_bytes).map_err(|_| INVALID)?;
    let bytes = BASE64_STANDARD
        .decode(signature.value)
        .map_err(|_| INVALID)?;
    let signature = Signature::from_slice(&bytes).map_err(|_| INVALID)?;
    let message = format!("{DOMAIN}{}", envelope.payload);
    key.verify_strict(message.as_bytes(), &signature)
        .map_err(|_| INVALID)?;
    Ok((envelope.payload, BASE64_STANDARD.encode(key_bytes)))
}
