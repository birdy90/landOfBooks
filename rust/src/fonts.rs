//! Fonts that come with an EPUB: `@font-face` rules and the two ways to obfuscate files.

use sha1::{Digest, Sha1};

/// One `@font-face` rule. The path is as written in the style sheet.
#[derive(Debug, Clone, PartialEq)]
pub struct Face {
    pub family: String,
    pub src: String,
}

/// Declarations of a rule. Semicolons inside brackets and quotes do not end one.
fn declarations(body: &str) -> Vec<(String, String)> {
    let (mut out, mut start, mut depth, mut quote) = (vec![], 0, 0, None);
    let mut push = |part: &str| {
        if let Some((name, value)) = part.split_once(':') {
            out.push((name.trim().to_ascii_lowercase(), value.trim().to_owned()));
        }
    };
    for (i, c) in body.char_indices() {
        match (quote, c) {
            (Some(q), c) if c == q => quote = None,
            (Some(_), _) => {}
            (None, '"' | '\'') => quote = Some(c),
            (None, '(') => depth += 1,
            (None, ')') => depth -= 1,
            (None, ';') if depth <= 0 => {
                push(&body[start..i]);
                start = i + 1;
            }
            _ => {}
        }
    }
    push(&body[start..]);
    out
}

fn without_comments(css: &str) -> String {
    let mut out = String::with_capacity(css.len());
    let mut rest = css;
    while let Some(i) = rest.find("/*") {
        out.push_str(&rest[..i]);
        rest = rest[i..].find("*/").map_or("", |j| &rest[i + j + 2..]);
    }
    out + rest
}

pub fn faces(css: &str) -> Vec<Face> {
    if !css.contains("@font-face") {
        return vec![];
    }
    let unquote = |s: &str| s.trim().trim_matches(['"', '\'']).to_owned();
    let mut out = vec![];
    for rule in without_comments(css).split("@font-face").skip(1) {
        let body = rule.split_once('{').and_then(|(_, r)| r.split_once('}')).map_or("", |r| r.0);
        let all = declarations(body);
        let get = |name: &str| all.iter().find(|(n, _)| n == name).map(|(_, v)| v.as_str());
        let (Some(family), Some(src)) = (get("font-family"), get("src")) else { continue };
        let urls = src.split("url(").skip(1).filter_map(|u| u.split_once(')')).map(|u| unquote(u.0));
        // Nothing from the network, and nothing packed into the sheet itself.
        if let Some(src) = urls.into_iter().find(|u| !u.contains(':')) {
            out.push(Face { family: unquote(family).to_lowercase(), src });
        }
    }
    out
}

/// Undoes the obfuscation named in `encryption.xml`. `id` is the book's identifier.
pub fn restore(bytes: &mut [u8], algorithm: &str, id: &str) {
    let (key, length): (Vec<u8>, usize) = if algorithm.contains("adobe") {
        let hex: String = id.rsplit(':').next().unwrap_or(id).chars().filter(|c| c.is_ascii_hexdigit()).collect();
        let key = (0..hex.len() / 2).filter_map(|i| u8::from_str_radix(&hex[i * 2..i * 2 + 2], 16).ok());
        (key.collect(), 1024)
    } else if algorithm.contains("idpf") {
        let id: String = id.chars().filter(|c| !matches!(c, ' ' | '\t' | '\r' | '\n')).collect();
        (Sha1::digest(id.as_bytes()).to_vec(), 1040)
    } else {
        return;
    };
    if key.is_empty() {
        return;
    }
    for (i, b) in bytes.iter_mut().take(length).enumerate() {
        *b ^= key[i % key.len()];
    }
}
