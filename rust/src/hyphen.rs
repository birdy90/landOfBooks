//! Soft hyphens for Russian and English.

use std::sync::OnceLock;

use hyphenation::{Hyphenator, Language, Load, Standard};

pub const SOFT_HYPHEN: char = '\u{AD}';

/// Shorter words are never split.
const MIN_LETTERS: usize = 6;

fn dictionary(cyrillic: bool) -> &'static Standard {
    static RU: OnceLock<Standard> = OnceLock::new();
    static EN: OnceLock<Standard> = OnceLock::new();
    let load = |lang, mut bytes: &[u8]| {
        Standard::from_reader(lang, &mut bytes).expect("bundled dictionary is valid")
    };
    if cyrillic {
        RU.get_or_init(|| {
            load(Language::Russian, include_bytes!("../assets/hyphenation/ru.standard.bincode"))
        })
    } else {
        EN.get_or_init(|| {
            load(Language::EnglishUS, include_bytes!("../assets/hyphenation/en-us.standard.bincode"))
        })
    }
}

pub fn hyphenate(text: &str) -> String {
    let mut out = String::with_capacity(text.len() + text.len() / 8);
    let mut rest = text;
    while !rest.is_empty() {
        let word_len = rest.find(|c: char| !c.is_alphabetic()).unwrap_or(rest.len());
        let (word, tail) = rest.split_at(word_len);
        push_word(word, &mut out);
        let gap = tail.find(char::is_alphabetic).unwrap_or(tail.len());
        out.push_str(&tail[..gap]);
        rest = &tail[gap..];
    }
    out
}

fn push_word(word: &str, out: &mut String) {
    let cyrillic = word.chars().all(|c| matches!(c, '\u{400}'..='\u{4FF}'));
    let latin = word.is_ascii();
    if word.chars().count() < MIN_LETTERS || !(cyrillic || latin) {
        out.push_str(word);
        return;
    }
    let mut from = 0;
    for at in dictionary(cyrillic).hyphenate(word).breaks {
        out.push_str(&word[from..at]);
        out.push(SOFT_HYPHEN);
        from = at;
    }
    out.push_str(&word[from..]);
}

/// Text for Look Up, copy and search.
pub fn strip_soft_hyphens(text: &str) -> String {
    text.replace(SOFT_HYPHEN, "")
}
