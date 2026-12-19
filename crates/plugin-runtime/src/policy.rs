use url::Url;

fn valid_label(label: &str) -> bool {
    (1..=63).contains(&label.len())
        && !label.starts_with('-')
        && !label.ends_with('-')
        && label
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-')
}

pub(super) fn valid_id(id: &str) -> bool {
    let Some((prefix, _)) = id.split_once('.') else {
        return false;
    };
    // The host may use an ID as a file stem. Windows resolves these device
    // names specially even in the presence of an extension.
    let reserved = matches!(prefix, "con" | "prn" | "aux" | "nul")
        || matches!(
            prefix.as_bytes(),
            [b'c', b'o', b'm', b'1'..=b'9'] | [b'l', b'p', b't', b'1'..=b'9']
        );
    id.len() <= 128
        && !reserved
        && prefix
            .as_bytes()
            .first()
            .is_some_and(u8::is_ascii_lowercase)
        && id.split('.').all(valid_label)
}

pub(super) fn valid_name(name: &str) -> bool {
    !name.is_empty() && name.trim() == name && name.chars().count() <= 64 && valid_text(name)
}

pub(super) fn valid_text(text: &str) -> bool {
    !text.chars().any(|c| {
        c.is_control()
            || matches!(c,
                '\u{061c}' | '\u{200b}'..='\u{200f}' | '\u{2028}'..='\u{202e}'
                | '\u{2066}'..='\u{2069}' | '\u{feff}')
    })
}

fn valid_host(host: &str) -> bool {
    let Some((_, tld)) = host.rsplit_once('.') else {
        return false;
    };
    host.len() <= 253
        && host
            .split('.')
            .all(|label| valid_label(label) && !label.starts_with("xn--"))
        && tld.len() >= 2
        && tld.bytes().all(|b| b.is_ascii_lowercase())
        && !matches!(
            tld,
            "localhost"
                | "local"
                | "internal"
                | "arpa"
                | "intranet"
                | "home"
                | "lan"
                | "corp"
                | "onion"
                | "test"
                | "invalid"
                | "example"
        )
}

pub(super) fn validate_hosts(hosts: &[String]) -> Result<(), String> {
    if !(1..=8).contains(&hosts.len())
        || hosts
            .iter()
            .enumerate()
            .any(|(i, host)| !valid_host(host) || hosts[..i].contains(host))
    {
        return Err("请声明 1 至 8 个互不重复的小写完整域名".into());
    }
    Ok(())
}

/// Enforce an exact HTTPS origin before any I/O. This cannot verify what a
/// domain resolves to. The consumer must reject non-public destination IPs at
/// connection time, and must disable redirects or validate every hop.
pub fn validate_url(url: &str, hosts: &[String]) -> Result<String, String> {
    const INVALID: &str = "音源必须返回已声明域名的 HTTPS 直链";
    const MAX_BYTES: usize = 8192;
    if url.len() > MAX_BYTES
        || url.contains(['\\', '#'])
        || url.chars().any(|c| c.is_control() || c.is_whitespace())
    {
        return Err(INVALID.into());
    }
    // Check literal authority as well as the parsed host. Avoid URL-parser
    // differences over escaped hosts, credentials, ports and extra slashes.
    let authority = url
        .strip_prefix("https://")
        .and_then(|s| s.split(['/', '?']).next())
        .ok_or(INVALID)?;
    if !valid_host(authority) || !hosts.iter().any(|host| host == authority) {
        return Err(INVALID.into());
    }
    let parsed = Url::parse(url).map_err(|_| INVALID)?;
    if parsed.domain() != Some(authority) || parsed.as_str().len() > MAX_BYTES {
        return Err(INVALID.into());
    }
    Ok(parsed.into())
}
