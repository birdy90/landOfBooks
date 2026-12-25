//! Search in the text of a book: the words as typed, and other forms of the same words.

use rust_stemmers::{Algorithm, Stemmer};

/// Small letters, `ё` as `е`. Always one character for one.
fn fold(c: char) -> char {
    match c.to_lowercase().next().unwrap_or(c) {
        'ё' => 'е',
        c => c,
    }
}

/// The accent that some Russian books put over a stressed vowel.
const STRESS: char = '\u{301}';

fn is_word(c: char) -> bool {
    c.is_alphanumeric() || c == STRESS || c == '\u{AD}'
}

/// Words as ranges of characters.
fn words(text: &[char]) -> Vec<(usize, usize)> {
    let mut out = Vec::new();
    let mut from = None;
    for (i, &c) in text.iter().chain([&' ']).enumerate() {
        match (is_word(c), from) {
            (true, None) => from = Some(i),
            (false, Some(f)) => {
                out.push((f, i));
                from = None;
            }
            _ => {}
        }
    }
    out
}

/// What all forms of a word have in common. There may be two, because Russian drops a
/// vowel in some of them: `замок`, `замка`.
fn stems(word: &[char], russian: &Stemmer, english: &Stemmer) -> Vec<String> {
    let word: String = word.iter().filter(|&&c| c != STRESS && c != '\u{AD}').collect();
    let cyrillic = word.chars().any(|c| matches!(c, '\u{400}'..='\u{4FF}'));
    let stem = if cyrillic { russian.stem(&word) } else { english.stem(&word) }.into_owned();
    let letters: Vec<char> = stem.chars().collect();
    let n = letters.len();
    let is_dropped = cyrillic
        && n >= 3
        && matches!(letters[n - 2], 'о' | 'е')
        && matches!(letters[n - 1], 'к' | 'ц' | 'н' | 'л' | 'р')
        && !"аеиоуыэюя".contains(letters[n - 3]);
    if !is_dropped {
        return vec![stem];
    }
    let short = letters[..n - 2].iter().chain([&letters[n - 1]]).collect();
    vec![stem, short]
}

/// Where `wanted` is in `text`, as starts and ends in UTF-16 units, in order.
pub fn find(text: &str, wanted: &str) -> Vec<(u32, u32)> {
    let all: Vec<char> = text.chars().map(fold).collect();
    let needle: Vec<char> = wanted.chars().map(fold).collect();
    if needle.is_empty() {
        return vec![];
    }
    let mut found = Vec::new();
    let mut at = 0;
    while at + needle.len() <= all.len() {
        if all[at] == needle[0] && all[at..at + needle.len()] == needle[..] {
            found.push((at, at + needle.len()));
            at += needle.len();
        } else {
            at += 1;
        }
    }

    let russian = Stemmer::create(Algorithm::Russian);
    let english = Stemmer::create(Algorithm::English);
    let sought: Vec<Vec<String>> =
        words(&needle).iter().map(|&(a, b)| stems(&needle[a..b], &russian, &english)).collect();
    if !sought.is_empty() {
        let here = words(&all);
        let stemmed: Vec<Vec<String>> =
            here.iter().map(|&(a, b)| stems(&all[a..b], &russian, &english)).collect();
        for (i, run) in stemmed.windows(sought.len()).enumerate() {
            if run.iter().zip(&sought).all(|(a, b)| a.iter().any(|s| b.contains(s))) {
                found.push((here[i].0, here[i + sought.len() - 1].1));
            }
        }
    }

    // One hit for what both ways found.
    found.sort_unstable();
    let mut merged: Vec<(usize, usize)> = Vec::new();
    for (from, to) in found {
        match merged.last_mut() {
            Some(last) if from < last.1 => last.1 = last.1.max(to),
            _ => merged.push((from, to)),
        }
    }

    let mut units = vec![0u32];
    for c in text.chars() {
        units.push(units[units.len() - 1] + c.len_utf16() as u32);
    }
    merged.into_iter().map(|(a, b)| (units[a], units[b])).collect()
}
