//! The loose HTML of MOBI books made into XML that the parser takes, cut into pieces
//! that can be laid out one at a time.

/// Larger pieces are cut at the next paragraph.
const PIECE: usize = 120_000;
/// Elements open at once. Loose HTML often never closes them.
const MOST_OPEN: usize = 200;

#[derive(Default)]
pub struct Html {
    /// Well formed documents.
    pub pieces: Vec<String>,
    /// Level, id and text of each heading.
    pub headings: Vec<(u32, String, String)>,
    /// Target id and text of each link inside the book.
    pub links: Vec<(String, String)>,
}

struct Tag<'a> {
    name: String,
    attrs: Vec<(String, String)>,
    is_end: bool,
    is_empty: bool,
    rest: &'a str,
}

/// The tag at the start of `s`, which begins with `<`.
fn tag(s: &str) -> Option<Tag<'_>> {
    let is_name = |c: char| c.is_ascii_alphanumeric() || matches!(c, ':' | '_' | '-');
    let mut at = &s[1..];
    let is_end = at.starts_with('/');
    if is_end {
        at = &at[1..];
    }
    let end = at.find(|c| !is_name(c)).unwrap_or(at.len());
    if !at.starts_with(|c: char| c.is_ascii_alphabetic()) {
        return None;
    }
    let name = at[..end].to_ascii_lowercase();
    at = &at[end..];
    let mut attrs: Vec<(String, String)> = Vec::new();
    let mut is_empty = false;
    loop {
        at = at.trim_start();
        if let Some(rest) = at.strip_prefix('>') {
            return Some(Tag { name, attrs, is_end, is_empty, rest });
        }
        let c = at.chars().next()?;
        if c == '<' {
            return Some(Tag { name, attrs, is_end, is_empty, rest: at });
        }
        if !is_name(c) {
            is_empty = c == '/';
            at = &at[c.len_utf8()..];
            continue;
        }
        let end = at.find(|c| !is_name(c)).unwrap_or(at.len());
        let key = at[..end].to_ascii_lowercase();
        at = at[end..].trim_start();
        let mut value = "";
        if let Some(v) = at.strip_prefix('=') {
            let v = v.trim_start();
            match v.chars().next() {
                Some(quote @ ('"' | '\'')) => {
                    let close = v[1..].find(quote)? + 1;
                    value = &v[1..close];
                    at = &v[close + 1..];
                }
                _ => {
                    let end = v.find(|c: char| c.is_whitespace() || c == '>').unwrap_or(v.len());
                    value = &v[..end];
                    at = &v[end..];
                }
            }
        }
        if attrs.iter().all(|(k, _)| *k != key) {
            attrs.push((key, value.to_owned()));
        }
    }
}

/// `&` that starts no entity, and other characters that XML keeps for itself.
fn escape(text: &str, out: &mut String) {
    for (i, c) in text.char_indices() {
        match c {
            '&' => {
                let name = text[i + 1..].split(';').next().unwrap_or("");
                let is_entity = name.len() < text.len() - i - 1
                    && (1..=10).contains(&name.len())
                    && name.chars().all(|c| c.is_ascii_alphanumeric() || c == '#');
                out.push_str(if is_entity { "&" } else { "&amp;" });
            }
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            c if c < ' ' && !matches!(c, '\t' | '\n' | '\r') => {}
            c => out.push(c),
        }
    }
}

fn is_void(name: &str) -> bool {
    matches!(name, "br" | "hr" | "img" | "meta" | "link" | "input" | "col" | "area" | "base" | "wbr")
}

fn is_block(name: &str) -> bool {
    matches!(
        name,
        "p" | "div" | "h1" | "h2" | "h3" | "h4" | "h5" | "h6" | "ul" | "ol" | "li" | "table" | "blockquote" | "pre"
    )
}

struct Builder {
    out: Html,
    piece: String,
    open: Vec<String>,
    /// Ids of pieces that show nothing, for the next one.
    has_content: bool,
    heading: Option<(u32, String, String)>,
    link: Option<(String, String)>,
}

impl Builder {
    fn close_to(&mut self, depth: usize) {
        while self.open.len() > depth {
            let Some(name) = self.open.pop() else { break };
            self.piece.push_str("</");
            self.piece.push_str(&name);
            self.piece.push('>');
            self.ended(&name);
        }
    }

    fn ended(&mut self, name: &str) {
        if name.len() == 2 && name.starts_with('h') {
            if let Some((level, id, text)) = self.heading.take() {
                let text = text.split_whitespace().collect::<Vec<_>>().join(" ");
                if !text.is_empty() && level <= 3 {
                    self.out.headings.push((level, id, text));
                }
            }
        }
        if name == "a" {
            if let Some((target, text)) = self.link.take() {
                let text = text.split_whitespace().collect::<Vec<_>>().join(" ");
                self.out.links.push((target, text));
            }
        }
    }

    /// Ends the piece. Elements that are open go on in the next one.
    fn cut(&mut self) {
        if !self.has_content {
            return;
        }
        let open = self.open.clone();
        self.close_to(0);
        self.out.pieces.push(format!("<html><body>{}</body></html>", self.piece));
        self.piece.clear();
        self.has_content = false;
        for name in open.into_iter().filter(|n| n != "a") {
            self.piece.push('<');
            self.piece.push_str(&name);
            self.piece.push('>');
            self.open.push(name);
        }
    }

    fn text(&mut self, text: &str) {
        if !text.trim().is_empty() {
            self.has_content = true;
        }
        if let Some((_, _, t)) = &mut self.heading {
            t.push_str(text);
        }
        if let Some((_, t)) = &mut self.link {
            t.push_str(text);
        }
        escape(text, &mut self.piece);
    }

    fn start(&mut self, tag: &Tag) {
        let name = tag.name.as_str();
        if is_block(name) {
            if self.piece.len() > PIECE {
                self.cut();
            }
            // A paragraph ends where another block begins.
            if let Some(at) = self.open.iter().rposition(|n| n == "p") {
                self.close_to(at);
            }
        }
        if self.open.len() >= MOST_OPEN {
            self.close_to(MOST_OPEN - 1);
        }
        let mut attrs: Vec<(String, String)> = tag
            .attrs
            .iter()
            .filter(|(k, _)| !k.contains(':') && !k.starts_with("xmlns"))
            .cloned()
            .collect();
        if let Some(at) = attrs.iter().position(|(k, _)| k == "align") {
            let (_, to) = attrs.remove(at);
            attrs.push(("style".into(), format!("text-align: {to}")));
        }
        if name.len() == 2 && name.starts_with('h') && name.ends_with(|c: char| c.is_ascii_digit()) {
            let id = match attrs.iter().find(|(k, _)| k == "id") {
                Some((_, id)) => id.clone(),
                None => {
                    let id = format!("lob-h{}", self.out.headings.len() + 1);
                    attrs.push(("id".into(), id.clone()));
                    id
                }
            };
            let level = u32::from(name.as_bytes()[1] - b'0');
            self.heading = Some((level, id, String::new()));
        }
        if name == "a" {
            if let Some((_, href)) = attrs.iter().find(|(k, v)| k == "href" && v.starts_with('#')) {
                self.link = Some((href[1..].to_owned(), String::new()));
            }
        }
        self.piece.push('<');
        self.piece.push_str(name);
        for (key, value) in &attrs {
            self.piece.push(' ');
            self.piece.push_str(key);
            self.piece.push_str("=\"");
            escape(value, &mut self.piece);
            self.piece.push('"');
        }
        if is_void(name) || tag.is_empty {
            self.piece.push_str("/>");
            self.has_content |= name == "img";
        } else {
            self.piece.push('>');
            self.open.push(name.to_owned());
        }
    }
}

/// `breaks` are elements that start a new piece.
pub fn tidy(html: &str, breaks: &[&str]) -> Html {
    let mut b = Builder {
        out: Html::default(),
        piece: String::new(),
        open: Vec::new(),
        has_content: false,
        heading: None,
        link: None,
    };
    let mut rest = html;
    while let Some(at) = rest.find('<') {
        b.text(&rest[..at]);
        rest = &rest[at..];
        if let Some(comment) = rest.strip_prefix("<!--") {
            rest = comment.find("-->").map_or("", |end| &comment[end + 3..]);
            continue;
        }
        if rest.starts_with("<!") || rest.starts_with("<?") {
            rest = rest.find('>').map_or("", |end| &rest[end + 1..]);
            continue;
        }
        let Some(tag) = tag(rest) else {
            b.text("<");
            rest = &rest[1..];
            continue;
        };
        rest = tag.rest;
        let name = tag.name.as_str();
        if breaks.contains(&name) {
            if !tag.is_end {
                b.cut();
            }
            continue;
        }
        if matches!(name, "head" | "style" | "script" | "title") {
            if !tag.is_end && !tag.is_empty {
                // Nothing in it is text of the book.
                let close = format!("</{name}");
                let end = rest
                    .as_bytes()
                    .windows(close.len())
                    .position(|w| w.eq_ignore_ascii_case(close.as_bytes()));
                rest = end.map_or("", |end| &rest[end..]);
            }
            continue;
        }
        if name.contains(':') || matches!(name, "html" | "body") {
            continue;
        }
        if tag.is_end {
            if let Some(at) = b.open.iter().rposition(|n| n == name) {
                b.close_to(at);
            }
            continue;
        }
        b.start(&tag);
    }
    b.text(rest);
    b.cut();
    b.out
}
