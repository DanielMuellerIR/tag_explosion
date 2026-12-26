pub fn language_code(locale: &str) -> Option<&'static str> {
    let tag = locale.trim().split(['_', '-', '.', '@']).next()?;
    if tag.eq_ignore_ascii_case("de") {
        Some("de")
    } else if tag.eq_ignore_ascii_case("en") {
        Some("en")
    } else {
        None
    }
}

#[cfg(windows)]
fn windows_ui_language() -> Option<&'static str> {
    use windows_sys::Win32::Globalization::GetUserDefaultUILanguage;
    // PRIMARYLANGID(langid) = langid & 0x03FF; LANG_GERMAN = 0x07
    let lang_id = unsafe { GetUserDefaultUILanguage() };
    let primary = lang_id & 0x03FF;
    if primary == 0x07 {
        Some("de")
    } else {
        Some("en")
    }
}

pub fn language() -> &'static str {
    if let Ok(explicit) = std::env::var("TAGX_DESKTOP_LANGUAGE") {
        if let Some(language) = language_code(&explicit) {
            return language;
        }
    }
    if let Ok(preferred) = std::env::var("LANGUAGE") {
        if let Some(language) = preferred.split(':').find_map(language_code) {
            return language;
        }
    }
    if let Some(from_env) = ["LC_ALL", "LC_MESSAGES", "LANG"]
        .iter()
        .filter_map(|key| std::env::var(key).ok())
        .find(|locale| !locale.trim().is_empty())
        .as_deref()
        .and_then(language_code)
    {
        return from_env;
    }
    #[cfg(windows)]
    if let Some(win_lang) = windows_ui_language() {
        return win_lang;
    }
    "en"
}

pub fn text(german: &'static str, english: &'static str) -> &'static str {
    if language() == "de" {
        german
    } else {
        english
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_german_and_english_locales() {
        assert_eq!(language_code("de_DE.UTF-8"), Some("de"));
        assert_eq!(language_code("de-AT"), Some("de"));
        assert_eq!(language_code("en_US.UTF-8"), Some("en"));
        assert_eq!(language_code("EN-GB"), Some("en"));
        assert_eq!(language_code("fr_FR"), None);
        assert_eq!(language_code(""), None);
    }
}
