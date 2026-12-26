use base64::{engine::general_purpose::STANDARD, Engine};
use minisign_verify::{PublicKey, Signature};
use reqwest::{redirect, Client, Url};
use serde::Deserialize;
use sha2::{Digest, Sha256};
use std::time::Duration;

pub const FEED: &str =
    "https://github.com/DanielMuellerIR/tag_explosion/releases/download/linux-stable/linux-feed.json";
pub const WINDOWS_FEED: &str =
    "https://github.com/DanielMuellerIR/tag_explosion/releases/download/windows-stable/windows-feed.json";
const DOWNLOAD_BASE: &str = "https://github.com/DanielMuellerIR/tag_explosion/releases/download";
const MAX_FEED: usize = 32 * 1024;
const MAX_PACKAGE: usize = 512 * 1024 * 1024;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum PlatformFeed {
    LinuxAppImage,
    WindowsNsis,
}

impl PlatformFeed {
    fn package_type(self) -> &'static str {
        match self {
            Self::LinuxAppImage => "appimage",
            Self::WindowsNsis => "nsis",
        }
    }

    fn expected_url(self, version: &str) -> String {
        match self {
            Self::LinuxAppImage => {
                format!("{DOWNLOAD_BASE}/v{version}/TagExplosion-{version}-x86_64.AppImage")
            }
            Self::WindowsNsis => {
                format!("{DOWNLOAD_BASE}/v{version}/TagExplosion-{version}-windows-x64-setup.exe")
            }
        }
    }

    fn debug_download_name(self) -> &'static str {
        match self {
            Self::LinuxAppImage => "download.AppImage",
            Self::WindowsNsis => "download-setup.exe",
        }
    }
}

#[derive(Deserialize)]
struct Envelope {
    payload: String,
    signature: String,
}

#[derive(Deserialize)]
pub struct Offer {
    schema: u32,
    product: String,
    arch: String,
    package: String,
    pub version: String,
    pub notes: String,
    url: String,
    size: usize,
    sha256: String,
    signature: String,
}

fn version_parts(value: &str) -> Option<[u64; 3]> {
    let parts: [&str; 3] = value.split('.').collect::<Vec<_>>().try_into().ok()?;
    let mut result = [0; 3];
    for (number, part) in result.iter_mut().zip(parts) {
        *number = part.parse().ok()?;
        if number.to_string() != part {
            return None;
        }
    }
    Some(result)
}

fn minisign_text(encoded: &str) -> Result<String, String> {
    let bytes = STANDARD
        .decode(encoded.trim())
        .map_err(|error| error.to_string())?;
    String::from_utf8(bytes).map_err(|error| error.to_string())
}

pub fn verify(bytes: &[u8], signature: &str, key: &str) -> Result<(), String> {
    let key = PublicKey::decode(&minisign_text(key)?).map_err(|error| error.to_string())?;
    let signature =
        Signature::decode(&minisign_text(signature)?).map_err(|error| error.to_string())?;
    key.verify(bytes, &signature, false)
        .map_err(|error| error.to_string())
}

fn trusted_download(url: &Url) -> bool {
    url.scheme() == "https"
        && matches!(
            url.host_str(),
            Some(
                "github.com"
                    | "release-assets.githubusercontent.com"
                    | "objects.githubusercontent.com"
            )
        )
        && url.username().is_empty()
        && url.password().is_none()
        && url.port().is_none()
}

fn client() -> Result<Client, String> {
    // Dieselbe TLS-Implementierung wie der mitgelieferte Tauri-Updater.
    if rustls::crypto::CryptoProvider::get_default().is_none() {
        let _ = rustls::crypto::ring::default_provider().install_default();
    }
    Client::builder()
        .connect_timeout(Duration::from_secs(15))
        .redirect(redirect::Policy::custom(|attempt| {
            if attempt.previous().len() < 5 && trusted_download(attempt.url()) {
                attempt.follow()
            } else {
                attempt.error("Untrusted update redirect")
            }
        }))
        .build()
        .map_err(|error| error.to_string())
}

async fn get(
    url: &str,
    limit: usize,
    timeout: Duration,
    progress: impl Fn(usize),
) -> Result<Vec<u8>, String> {
    let mut response = client()?
        .get(url)
        .timeout(timeout)
        .send()
        .await
        .and_then(reqwest::Response::error_for_status)
        .map_err(|error| error.to_string())?;
    if response
        .content_length()
        .is_some_and(|size| size > limit as u64)
    {
        return Err("Update exceeds declared size".into());
    }
    let mut bytes = Vec::new();
    while let Some(chunk) = response.chunk().await.map_err(|error| error.to_string())? {
        if chunk.len() > limit - bytes.len() {
            return Err("Update exceeds declared size".into());
        }
        bytes.extend_from_slice(&chunk);
        progress(bytes.len());
    }
    Ok(bytes)
}

pub fn parse_offer_for(
    platform: PlatformFeed,
    raw: &[u8],
    key: &str,
    current: &str,
    channel: &str,
) -> Result<Option<Offer>, String> {
    let envelope: Envelope = serde_json::from_slice(raw).map_err(|error| error.to_string())?;
    verify(envelope.payload.as_bytes(), &envelope.signature, key)?;
    let mut offer: Offer =
        serde_json::from_str(&envelope.payload).map_err(|error| error.to_string())?;
    let candidate = version_parts(&offer.version).ok_or("Invalid signed update version")?;
    let installed = version_parts(current).ok_or("Invalid installed version")?;
    let expected = platform.expected_url(&offer.version);
    if offer.schema != 1
        || offer.product != "tag-explosion"
        || offer.arch != "x86_64"
        || offer.package != platform.package_type()
        || offer.url != expected
        || offer.size == 0
        || offer.size > MAX_PACKAGE
        || offer.notes.len() > 12_000
        || offer.sha256.len() != 64
        || !offer
            .sha256
            .bytes()
            .all(|byte| matches!(byte, b'0'..=b'9' | b'a'..=b'f'))
    {
        return Err("Invalid signed update metadata".into());
    }
    if cfg!(debug_assertions) && channel.starts_with("http://127.0.0.1:") {
        offer.url = Url::parse(channel)
            .and_then(|url| url.join(platform.debug_download_name()))
            .map_err(|error| error.to_string())?
            .to_string();
    }
    Ok((candidate > installed).then_some(offer))
}

pub async fn check(channel: &str, key: &str, current: &str) -> Result<Option<Offer>, String> {
    check_for(PlatformFeed::LinuxAppImage, channel, key, current).await
}

pub async fn check_for(
    platform: PlatformFeed,
    channel: &str,
    key: &str,
    current: &str,
) -> Result<Option<Offer>, String> {
    let raw = get(channel, MAX_FEED, Duration::from_secs(30), |_| {}).await?;
    parse_offer_for(platform, &raw, key, current, channel)
}

impl Offer {
    pub async fn download(
        &self,
        key: &str,
        progress: impl Fn(usize, usize),
    ) -> Result<Vec<u8>, String> {
        let bytes = get(&self.url, self.size, Duration::from_secs(600), |bytes| {
            progress(bytes, self.size)
        })
        .await?;
        if bytes.len() != self.size || format!("{:x}", Sha256::digest(&bytes)) != self.sha256 {
            return Err("Update does not match signed package size or digest".into());
        }
        verify(&bytes, &self.signature, key)?;
        Ok(bytes)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const PUBLIC_KEY: &str = "dW50cnVzdGVkIGNvbW1lbnQ6IHN5bnRoZXRpYyB0ZXN0IGtleQpSV1RYUlF1cUtoM1FBZlB1cDZGQ09sUkFlcXV1OENRT0hNUGsrdHowN01hN2xJWEluWmlEWmpCSAo=";
    const SIGNATURE: &str = "dW50cnVzdGVkIGNvbW1lbnQ6IHNpZ25lZCB0ZXN0IGZpeHR1cmUKUlVUWFJRdXFLaDNRQWRxR3VwcEpYUTZ0T1Q2YVErVmJBckpCa3JFMHNTR1JUd0Jja21CKzZmTU9ySWVQa3I1VlZhTi9xM2gyOFhlWFN2eEhzRW43dXpteElGWUhOdlJpRmdzPQp0cnVzdGVkIGNvbW1lbnQ6IHN5bnRoZXRpYyBmZWVkIGZpeHR1cmUKT2tJejNkZE1EVUxpc0FtWkZvYkF4Q290NG9MeHZiNDdaaVdCcWtPZzNLWnM4bDJ1eFYzNTdidmV2UVVyU1pyRWpxNU9DNlJYalM4VVgyZjNxb3dmQkE9PQo=";
    const PAYLOAD: &str = r#"{"arch":"x86_64","notes":"Fixture","package":"appimage","product":"tag-explosion","schema":1,"sha256":"ab87282bca35205c3c102076e513a7cc5ca475c0923f2e4a21b7f25987e7a1bf","signature":"dW50cnVzdGVkIGNvbW1lbnQ6IHNpZ25lZCB0ZXN0IGZpeHR1cmUKUlVUWFJRdXFLaDNRQWU1R3pkYVJtaEJObE5XWW5VOGt5WnZtSDVXNERlVWl6dkNscHYyZDd6eVdTY25BWEhRTjRFdS95aWdSc0xJY1N0QzQ4M2FmalFiN25OdEJtam5GV0FjPQp0cnVzdGVkIGNvbW1lbnQ6IHN5bnRoZXRpYyBmZWVkIGZpeHR1cmUKQ0tpSytPenNWLzhuRnZDQjBrUi94OG9BL2h4V3BuVFRPWGZrdEdUNW1oL0hGWlRzcG5VL3luWjVYM0gzUDlzNS8vQ2QyckVmcWhlUlRFVlEyMG5xQWc9PQo=","size":18,"url":"https://github.com/DanielMuellerIR/tag_explosion/releases/download/v2.0.0/TagExplosion-2.0.0-x86_64.AppImage","version":"2.0.0"}"#;

    #[test]
    fn signed_manifest_binds_payload_version_and_package() {
        let raw = serde_json::to_vec(&serde_json::json!({
            "payload": PAYLOAD, "signature": SIGNATURE,
        }))
        .unwrap();

        let offer = parse_offer_for(PlatformFeed::LinuxAppImage, &raw, PUBLIC_KEY, "1.0.0", FEED)
            .unwrap()
            .unwrap();
        assert_eq!(offer.version, "2.0.0");
        verify(b"Test package bytes", &offer.signature, PUBLIC_KEY).unwrap();
        assert!(verify(b"Other package", &offer.signature, PUBLIC_KEY).is_err());
        assert!(
            parse_offer_for(PlatformFeed::LinuxAppImage, &raw, PUBLIC_KEY, "2.0.0", FEED)
                .unwrap()
                .is_none()
        );
        // Linux-AppImage-Manifest darf von einem Windows-Feed niemals akzeptiert werden.
        assert!(parse_offer_for(
            PlatformFeed::WindowsNsis,
            &raw,
            PUBLIC_KEY,
            "1.0.0",
            WINDOWS_FEED
        )
        .is_err());
        let modified =
            serde_json::json!({"payload": format!("{PAYLOAD} "), "signature": SIGNATURE});
        assert!(parse_offer_for(
            PlatformFeed::LinuxAppImage,
            modified.to_string().as_bytes(),
            PUBLIC_KEY,
            "1.0.0",
            FEED
        )
        .is_err());
    }
}
