use crate::localization::text;
use serde_json::{json, Value};

pub const SERVICE_NAME: &str = "io.github.danielmuellerir.tagexplosion.online-lookup";
pub const ALLOWED_ACCOUNTS: [&str; 2] = ["discogs-token", "acoustid-client-key"];

pub fn is_allowed_account(account: &str) -> bool {
    ALLOWED_ACCOUNTS.contains(&account)
}

pub fn credential_field_name(account: &str) -> Option<&'static str> {
    match account {
        "discogs-token" => Some("discogsToken"),
        "acoustid-client-key" => Some("acoustIDKey"),
        _ => None,
    }
}

/// Liest einen Online-Lookup-Schlüssel aus dem System-Schlüsselbund
/// (Linux Secret Service/keyutils, Windows Credential Manager, macOS Keychain).
pub fn load_credential_payload(account: &str) -> Result<Value, String> {
    let field = credential_field_name(account)
        .ok_or_else(|| text("Unbekannter Dienst", "Unknown service").to_owned())?;
    let entry = keyring::Entry::new(SERVICE_NAME, account).map_err(|_| {
        text(
            "Schlüsselbund ist nicht verfügbar",
            "Keyring is unavailable",
        )
    })?;
    let value = match entry.get_password() {
        Ok(value) => Some(value),
        Err(keyring::Error::NoEntry) => None,
        Err(_) => {
            return Err(text(
                "Der Schlüsselbund ist nicht verfügbar oder gesperrt",
                "The keyring is unavailable or locked",
            )
            .into())
        }
    };
    Ok(json!({ field: value }))
}

/// Speichert oder entfernt einen Online-Lookup-Schlüssel im System-Schlüsselbund.
pub fn save_credential(account: &str, value: &str) -> Result<(), String> {
    if !is_allowed_account(account) {
        return Err(text("Unbekannter Dienst", "Unknown service").into());
    }
    let entry = keyring::Entry::new(SERVICE_NAME, account)
        .map_err(|_| text("Schlüsselbund nicht verfügbar", "Keyring is unavailable"))?;
    let result = if value.is_empty() {
        entry.delete_credential()
    } else {
        entry.set_password(value)
    };
    match result {
        Ok(()) | Err(keyring::Error::NoEntry) => Ok(()),
        Err(_) => Err(text(
            "Schlüsselbund ist gesperrt oder nicht verfügbar. Zugangsdaten wurden nicht gespeichert.",
            "The keyring is locked or unavailable. The credentials were not saved.",
        )
        .into()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn allowlist_rejects_unknown_accounts() {
        assert!(is_allowed_account("discogs-token"));
        assert!(is_allowed_account("acoustid-client-key"));
        assert!(!is_allowed_account("arbitrary-key"));
        assert_eq!(credential_field_name("discogs-token"), Some("discogsToken"));
        assert_eq!(
            credential_field_name("acoustid-client-key"),
            Some("acoustIDKey")
        );
        assert_eq!(credential_field_name("other"), None);
        assert!(save_credential("other", "secret").is_err());
        assert!(load_credential_payload("other").is_err());
    }
}
