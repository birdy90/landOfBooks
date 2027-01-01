//! The library database: books, reading positions, open tabs and settings.

use anyhow::{bail, Result};
use flutter_rust_bridge::frb;
use rusqlite::types::{Assign, FromSql, FromSqlResult, ToSql, ValueRef};
use rusqlite::{params, Connection, OptionalExtension, Row};

use crate::cover::Meta;

/// Each entry moves the schema one version forward. Never edit a released entry.
const MIGRATIONS: &[&str] = &[
    // M0 already created `setting` in some copies of the database.
    "CREATE TABLE IF NOT EXISTS setting (key TEXT PRIMARY KEY, value TEXT NOT NULL);
     CREATE TABLE book (
       id          INTEGER PRIMARY KEY,
       fingerprint TEXT NOT NULL UNIQUE,
       title       TEXT NOT NULL,
       author      TEXT NOT NULL,
       format      TEXT NOT NULL,
       path        TEXT NOT NULL,
       bookmark    BLOB NOT NULL,
       opened_at   INTEGER NOT NULL,
       -- 0: not made yet, 1: made, 2: the book has none
       cover       INTEGER NOT NULL DEFAULT 0,
       -- A book removed from the gallery keeps its place for the next time.
       hidden      INTEGER NOT NULL DEFAULT 0
     );
     CREATE INDEX book_recent ON book (hidden, opened_at DESC);
     CREATE TABLE reading (
       book_id  INTEGER PRIMARY KEY REFERENCES book (id) ON DELETE CASCADE,
       -- Page index for PDF and DjVu
       chapter  INTEGER NOT NULL,
       -- Characters from the chapter start; soft hyphens do not count
       offset   INTEGER NOT NULL,
       progress REAL NOT NULL
     );
     CREATE TABLE tab (
       place   INTEGER PRIMARY KEY,
       book_id INTEGER NOT NULL REFERENCES book (id) ON DELETE CASCADE
     );",
    // How a book is shown. zoom: 1 is the whole page, or the normal text size.
    // spread: see Spread.
    "ALTER TABLE book ADD COLUMN zoom REAL NOT NULL DEFAULT 1;
     ALTER TABLE book ADD COLUMN spread INTEGER NOT NULL DEFAULT 0;
     ALTER TABLE book ADD COLUMN cover_alone INTEGER NOT NULL DEFAULT 1;",
    // Pages of each chapter for one book, text setup and page size.
    "CREATE TABLE page_count (
       book_id INTEGER NOT NULL REFERENCES book (id) ON DELETE CASCADE,
       setup   TEXT NOT NULL,
       pages   TEXT NOT NULL,
       used_at INTEGER NOT NULL,
       PRIMARY KEY (book_id, setup)
     );",
    "ALTER TABLE book ADD COLUMN scroll INTEGER NOT NULL DEFAULT 0;",
    // Where a zoomed page is, see Book::pan_x.
    "ALTER TABLE book ADD COLUMN pan_x REAL NOT NULL DEFAULT 0;
     ALTER TABLE book ADD COLUMN pan_y REAL NOT NULL DEFAULT 0;",
    // Jumps to go back from, see Book::jumps, and the chosen cover color.
    "ALTER TABLE book ADD COLUMN jumps TEXT NOT NULL DEFAULT '';
     ALTER TABLE book ADD COLUMN cover_color INTEGER NOT NULL DEFAULT 0;",
    // Bookmarks and notes, see Mark.
    "CREATE TABLE mark (
       id         INTEGER PRIMARY KEY,
       book_id    INTEGER NOT NULL REFERENCES book (id) ON DELETE CASCADE,
       kind       INTEGER NOT NULL,
       chapter    INTEGER NOT NULL,
       offset     INTEGER NOT NULL,
       end_offset INTEGER NOT NULL,
       x          REAL NOT NULL,
       y          REAL NOT NULL,
       quote      TEXT NOT NULL,
       body       TEXT NOT NULL,
       created_at INTEGER NOT NULL
     );
     CREATE INDEX mark_book ON mark (book_id, chapter, offset);",
    // How PDF and DjVu books are remade for reading, see Book::crop and Book::reflow.
    "ALTER TABLE book ADD COLUMN crop INTEGER NOT NULL DEFAULT 0;
     ALTER TABLE book ADD COLUMN reflow INTEGER NOT NULL DEFAULT 0;",
    // Covers of PDFs were made with red and blue swapped: make them again.
    "UPDATE book SET cover = 0 WHERE format = 'pdf' AND cover = 1;",
    // Groups of the gallery, as relative paths with `/`. A book without one has ''.
    // The table also holds the groups that are empty.
    "ALTER TABLE book ADD COLUMN folder TEXT NOT NULL DEFAULT '';
     CREATE TABLE folder (path TEXT PRIMARY KEY);",
    // A note about a rectangle of a page, see Mark::width.
    "ALTER TABLE mark ADD COLUMN width REAL NOT NULL DEFAULT 0;
     ALTER TABLE mark ADD COLUMN height REAL NOT NULL DEFAULT 0;",
];

/// Whether there is a picture for a book in the gallery.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum Cover {
    #[default]
    NotMade,
    Made,
    /// The book has no picture.
    Absent,
    /// A picture the user chose.
    Chosen,
}

/// How many pages are next to each other.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum Spread {
    /// Nothing was chosen yet: as the kind of book goes.
    #[default]
    Unset,
    One,
    Two,
    /// As many as suit the width of the window.
    Auto,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum MarkKind {
    #[default]
    Bookmark,
    Note,
}

/// The database holds the place of a value in its enum, so new ones go at the end. A
/// number that is not known reads as the first.
macro_rules! stored {
    ($name:ident: $($value:ident),+) => {
        impl ToSql for $name {
            fn to_sql(&self, to: Assign) -> rusqlite::Result<()> {
                to.assign_int(*self as i64)
            }
        }

        impl FromSql for $name {
            fn column_result(value: ValueRef<'_>) -> FromSqlResult<Self> {
                let n = value.as_i64()?;
                let all = [$($name::$value),+];
                Ok(all.into_iter().find(|v| *v as i64 == n).unwrap_or_default())
            }
        }
    };
}

stored!(Cover: NotMade, Made, Absent, Chosen);
stored!(Spread: Unset, One, Two, Auto);
stored!(MarkKind: Bookmark, Note);

#[derive(Debug, Clone)]
pub struct Book {
    pub id: i64,
    pub title: String,
    pub author: String,
    pub format: String,
    pub path: String,
    pub cover: Cover,
    pub chapter: u32,
    pub offset: u32,
    pub progress: f64,
    pub zoom: f64,
    pub spread: Spread,
    pub cover_alone: bool,
    /// Shown as one long page.
    pub scroll: bool,
    /// The spot of a zoomed page in the middle of the window, in shares of the page.
    /// 0, 0 is the top left corner.
    pub pan_x: f64,
    pub pan_y: f64,
    /// Places the reader jumped from, oldest first, as Flutter wrote them.
    pub jumps: String,
    /// 0: the picture, or a color picked by the app. Otherwise a chosen color.
    pub cover_color: u8,
    /// PDF and DjVu: empty margins are cut off.
    pub crop: bool,
    /// PDF and DjVu: the text is set anew to fit the window.
    pub reflow: bool,
    /// The group of the gallery, see `Snapshot::folders`; empty without one.
    pub folder: String,
}

/// A bookmark or a note.
#[derive(Debug, Clone)]
#[frb]
pub struct Mark {
    /// 0 for one that is not saved yet.
    pub id: i64,
    pub kind: MarkKind,
    /// As in Book: the page for books of pages.
    pub chapter: u32,
    /// Characters from the chapter start; 0 for books of pages.
    pub offset: u32,
    /// Where the text of a note ends.
    pub end: u32,
    /// The spot of a note on a page, in shares of the page.
    pub x: f64,
    pub y: f64,
    /// The size of the rectangle of a note, which begins at the spot. 0 for a point.
    #[frb(default = 0.0)]
    pub width: f64,
    #[frb(default = 0.0)]
    pub height: f64,
    /// Words of the book at the mark.
    pub quote: String,
    /// What the reader wrote.
    pub body: String,
}

/// Everything the first screen needs, read at launch.
#[derive(Debug, Clone)]
pub struct Snapshot {
    pub books: Vec<Book>,
    pub tabs: Vec<i64>,
    pub settings: Vec<Setting>,
    /// Every group, also the empty ones. Those above a group are listed too.
    pub folders: Vec<String>,
}

#[derive(Debug, Clone)]
pub struct Setting {
    pub key: String,
    pub value: String,
}

const BOOK: &str = "SELECT id, title, author, format, path, cover, coalesce(chapter, 0),
    coalesce(offset, 0), coalesce(progress, 0), zoom, spread, cover_alone, scroll,
    pan_x, pan_y, jumps, cover_color, crop, reflow, folder FROM book LEFT JOIN reading ON book_id = id";

fn book(r: &Row) -> rusqlite::Result<Book> {
    Ok(Book {
        id: r.get(0)?,
        title: r.get(1)?,
        author: r.get(2)?,
        format: r.get(3)?,
        path: r.get(4)?,
        cover: r.get(5)?,
        chapter: r.get(6)?,
        offset: r.get(7)?,
        progress: r.get(8)?,
        zoom: r.get(9)?,
        spread: r.get(10)?,
        cover_alone: r.get(11)?,
        scroll: r.get(12)?,
        pan_x: r.get(13)?,
        pan_y: r.get(14)?,
        jumps: r.get(15)?,
        cover_color: r.get(16)?,
        crop: r.get(17)?,
        reflow: r.get(18)?,
        folder: r.get(19)?,
    })
}

/// A group is a relative path: names with `/` between them. It can become a real folder,
/// so nothing in it may lead elsewhere.
fn check_folder(path: &str) -> Result<()> {
    let is_bad = |name: &str| name.is_empty() || name == "." || name == ".." || name.contains('\0');
    if !path.is_empty() && path.split('/').any(is_bad) {
        bail!("That is not a name for a group.");
    }
    Ok(())
}

/// Lists a group and those above it.
fn list_folder(db: &Connection, path: &str) -> rusqlite::Result<()> {
    let ends = path.match_indices('/').map(|(i, _)| i).chain([path.len()]);
    for end in ends.filter(|&end| end > 0) {
        db.execute("INSERT OR IGNORE INTO folder VALUES (?1)", [&path[..end]])?;
    }
    Ok(())
}

fn now() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.as_millis() as i64)
}

pub struct Store {
    db: Connection,
}

impl Store {
    pub fn open(path: &str) -> Result<Self> {
        let mut db = Connection::open(path)?;
        db.pragma_update(None, "journal_mode", "WAL")?;
        db.pragma_update(None, "synchronous", "NORMAL")?;
        db.pragma_update(None, "foreign_keys", true)?;
        let version: u32 = db.pragma_query_value(None, "user_version", |r| r.get(0))?;
        let version = version as usize;
        if version > MIGRATIONS.len() {
            bail!("The library was made by a newer version of the app.");
        }
        for (i, sql) in MIGRATIONS.iter().enumerate().skip(version) {
            let tx = db.transaction()?;
            tx.execute_batch(sql)?;
            tx.pragma_update(None, "user_version", i as u32 + 1)?;
            tx.commit()?;
        }
        Ok(Store { db })
    }

    pub fn snapshot(&self) -> Result<Snapshot> {
        let mut q =
            self.db.prepare(&format!("{BOOK} WHERE hidden = 0 ORDER BY opened_at DESC, id DESC"))?;
        let books = q.query_map([], book)?.collect::<rusqlite::Result<_>>()?;
        let mut q = self.db.prepare("SELECT book_id FROM tab ORDER BY place")?;
        let tabs = q.query_map([], |r| r.get(0))?.collect::<rusqlite::Result<_>>()?;
        let mut q = self.db.prepare("SELECT key, value FROM setting")?;
        let settings = q
            .query_map([], |r| Ok(Setting { key: r.get(0)?, value: r.get(1)? }))?
            .collect::<rusqlite::Result<_>>()?;
        Ok(Snapshot { books, tabs, settings, folders: self.folders()? })
    }

    pub fn folders(&self) -> Result<Vec<String>> {
        let mut q = self.db.prepare("SELECT path FROM folder ORDER BY path")?;
        let folders = q.query_map([], |r| r.get(0))?.collect::<rusqlite::Result<_>>()?;
        Ok(folders)
    }

    pub fn add_folder(&mut self, path: &str) -> Result<()> {
        check_folder(path)?;
        let tx = self.db.transaction()?;
        list_folder(&tx, path)?;
        Ok(tx.commit()?)
    }

    /// Puts a book into a group, which comes into being if it must.
    pub fn set_folder(&mut self, id: i64, path: &str) -> Result<()> {
        check_folder(path)?;
        let tx = self.db.transaction()?;
        list_folder(&tx, path)?;
        tx.execute("UPDATE book SET folder = ?2 WHERE id = ?1", params![id, path])?;
        Ok(tx.commit()?)
    }

    /// Gives a group another path, with all that is in it. A group that is there already
    /// takes both contents. An empty `to` empties the group into the top of the gallery.
    pub fn move_folder(&mut self, from: &str, to: &str) -> Result<()> {
        check_folder(from)?;
        check_folder(to)?;
        if from.is_empty() || to.starts_with(&format!("{from}/")) {
            bail!("A group cannot be moved into itself.");
        }
        if from == to {
            return Ok(());
        }
        // What is in `from`: the group itself and all below it.
        const UNDER: &str = "= ?1 OR substr({}, 1, length(?1) + 1) = ?1 || '/'";
        let under = |column: &str| format!("{column} {}", UNDER.replace("{}", column));
        let moved = |path: &str| -> String {
            match (to, &path[from.len()..]) {
                ("", rest) => rest.trim_start_matches('/').to_owned(),
                (to, rest) => format!("{to}{rest}"),
            }
        };
        let tx = self.db.transaction()?;
        let paths: Vec<String> = {
            let mut q = tx.prepare(&format!("SELECT path FROM folder WHERE {}", under("path")))?;
            let rows = q.query_map([from], |r| r.get(0))?.collect::<rusqlite::Result<_>>()?;
            rows
        };
        let books: Vec<(i64, String)> = {
            let mut q =
                tx.prepare(&format!("SELECT id, folder FROM book WHERE {}", under("folder")))?;
            let rows = q
                .query_map([from], |r| Ok((r.get(0)?, r.get(1)?)))?
                .collect::<rusqlite::Result<_>>()?;
            rows
        };
        tx.execute(&format!("DELETE FROM folder WHERE {}", under("path")), [from])?;
        for path in &paths {
            list_folder(&tx, &moved(path))?;
        }
        for (id, path) in &books {
            tx.execute("UPDATE book SET folder = ?2 WHERE id = ?1", params![id, moved(path)])?;
        }
        Ok(tx.commit()?)
    }

    /// Takes groups off the list. Books keep theirs, so only empty groups go this way.
    pub fn drop_folders(&mut self, paths: &[String]) -> Result<()> {
        let tx = self.db.transaction()?;
        for path in paths {
            tx.execute("DELETE FROM folder WHERE path = ?1", [path])?;
        }
        Ok(tx.commit()?)
    }

    /// Ends all grouping.
    pub fn reset_folders(&mut self) -> Result<()> {
        let tx = self.db.transaction()?;
        tx.execute("DELETE FROM folder", [])?;
        tx.execute("UPDATE book SET folder = ''", [])?;
        Ok(tx.commit()?)
    }

    /// The books that were removed from the gallery.
    pub fn hidden(&self) -> Result<Vec<Book>> {
        let mut q =
            self.db.prepare(&format!("{BOOK} WHERE hidden = 1 ORDER BY opened_at DESC, id DESC"))?;
        let books = q.query_map([], book)?.collect::<rusqlite::Result<_>>()?;
        Ok(books)
    }

    /// Deletes a book for good, with its place, bookmarks and notes.
    pub fn forget(&self, id: i64) -> Result<()> {
        self.db.execute("DELETE FROM book WHERE id = ?1", [id])?;
        Ok(())
    }

    /// Lets a book go on with other contents.
    pub fn set_fingerprint(&self, id: i64, fingerprint: &str) -> Result<()> {
        self.db.execute("UPDATE book SET fingerprint = ?2 WHERE id = ?1", params![id, fingerprint])?;
        Ok(())
    }

    pub fn book(&self, id: i64) -> Result<Book> {
        Ok(self.db.query_row(&format!("{BOOK} WHERE id = ?1"), [id], book)?)
    }

    pub fn bookmark(&self, id: i64) -> Result<Vec<u8>> {
        Ok(self.db.query_row("SELECT bookmark FROM book WHERE id = ?1", [id], |r| r.get(0))?)
    }

    pub fn find(&self, fingerprint: &str) -> Result<Option<i64>> {
        Ok(self
            .db
            .query_row("SELECT id FROM book WHERE fingerprint = ?1", [fingerprint], |r| r.get(0))
            .optional()?)
    }

    pub fn insert(&self, m: &Meta, path: &str, bookmark: &[u8]) -> Result<i64> {
        self.db.execute(
            "INSERT INTO book (fingerprint, title, author, format, path, bookmark, opened_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![m.fingerprint, m.title, m.author, m.format.name(), path, bookmark, now()],
        )?;
        Ok(self.db.last_insert_rowid())
    }

    /// The file moved, or the system renewed the bookmark.
    pub fn set_file(&self, id: i64, path: &str, bookmark: &[u8]) -> Result<()> {
        self.db.execute(
            "UPDATE book SET path = ?2, bookmark = ?3 WHERE id = ?1",
            params![id, path, bookmark],
        )?;
        Ok(())
    }

    /// Moves a book to the front of the gallery.
    pub fn touch(&self, id: i64) -> Result<()> {
        self.db
            .execute("UPDATE book SET opened_at = ?2, hidden = 0 WHERE id = ?1", [id, now()])?;
        Ok(())
    }

    pub fn remove(&self, id: i64) -> Result<()> {
        self.db.execute("UPDATE book SET hidden = 1 WHERE id = ?1", [id])?;
        self.db.execute("DELETE FROM tab WHERE book_id = ?1", [id])?;
        Ok(())
    }

    pub fn set_cover(&self, id: i64, cover: Cover) -> Result<()> {
        self.db.execute("UPDATE book SET cover = ?2 WHERE id = ?1", params![id, cover])?;
        Ok(())
    }

    pub fn set_jumps(&self, id: i64, jumps: &str) -> Result<()> {
        self.db.execute("UPDATE book SET jumps = ?2 WHERE id = ?1", params![id, jumps])?;
        Ok(())
    }

    pub fn set_title(&self, id: i64, title: &str) -> Result<()> {
        self.db.execute("UPDATE book SET title = ?2 WHERE id = ?1", params![id, title])?;
        Ok(())
    }

    pub fn set_cover_color(&self, id: i64, color: u8) -> Result<()> {
        self.db.execute("UPDATE book SET cover_color = ?2 WHERE id = ?1", params![id, color])?;
        Ok(())
    }

    pub fn set_reading_mode(&self, id: i64, crop: bool, reflow: bool) -> Result<()> {
        self.db.execute(
            "UPDATE book SET crop = ?2, reflow = ?3 WHERE id = ?1",
            params![id, crop, reflow],
        )?;
        Ok(())
    }

    pub fn set_position(&self, id: i64, chapter: u32, offset: u32, progress: f64) -> Result<()> {
        self.db
            .prepare_cached(
                "INSERT INTO reading VALUES (?1, ?2, ?3, ?4) ON CONFLICT (book_id)
                 DO UPDATE SET chapter = ?2, offset = ?3, progress = ?4",
            )?
            .execute(params![id, chapter, offset, progress])?;
        Ok(())
    }

    pub fn set_view(
        &self,
        id: i64,
        zoom: f64,
        spread: Spread,
        cover_alone: bool,
        scroll: bool,
        pan_x: f64,
        pan_y: f64,
    ) -> Result<()> {
        self.db
            .prepare_cached(
                "UPDATE book SET zoom = ?2, spread = ?3, cover_alone = ?4, scroll = ?5,
                 pan_x = ?6, pan_y = ?7 WHERE id = ?1",
            )?
            .execute(params![id, zoom, spread, cover_alone, scroll, pan_x, pan_y])?;
        Ok(())
    }

    pub fn page_count(&self, id: i64, setup: &str) -> Result<Option<String>> {
        Ok(self
            .db
            .query_row(
                "UPDATE page_count SET used_at = ?3 WHERE book_id = ?1 AND setup = ?2
                 RETURNING pages",
                params![id, setup, now()],
                |r| r.get(0),
            )
            .optional()?)
    }

    /// Keeps the counts of the last few setups; every window size makes a new one.
    pub fn set_page_count(&self, id: i64, setup: &str, pages: &str) -> Result<()> {
        self.db.execute(
            "INSERT INTO page_count VALUES (?1, ?2, ?3, ?4) ON CONFLICT (book_id, setup)
             DO UPDATE SET pages = ?3, used_at = ?4",
            params![id, setup, pages, now()],
        )?;
        self.db.execute(
            "DELETE FROM page_count WHERE book_id = ?1 AND setup NOT IN
             (SELECT setup FROM page_count WHERE book_id = ?1 ORDER BY used_at DESC LIMIT 12)",
            [id],
        )?;
        Ok(())
    }

    /// Of one book, in reading order.
    pub fn marks(&self, book: i64) -> Result<Vec<Mark>> {
        let mut q = self.db.prepare(
            "SELECT id, kind, chapter, offset, end_offset, x, y, width, height, quote, body FROM mark
             WHERE book_id = ?1 ORDER BY chapter, offset, y, x, id",
        )?;
        let marks = q.query_map([book], |r| {
            Ok(Mark {
                id: r.get(0)?,
                kind: r.get(1)?,
                chapter: r.get(2)?,
                offset: r.get(3)?,
                end: r.get(4)?,
                x: r.get(5)?,
                y: r.get(6)?,
                width: r.get(7)?,
                height: r.get(8)?,
                quote: r.get(9)?,
                body: r.get(10)?,
            })
        })?;
        Ok(marks.collect::<rusqlite::Result<_>>()?)
    }

    pub fn add_mark(&self, book: i64, m: &Mark) -> Result<i64> {
        self.db.execute(
            "INSERT INTO mark (book_id, kind, chapter, offset, end_offset, x, y, quote, body,
             created_at, width, height) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)",
            params![
                book, m.kind, m.chapter, m.offset, m.end, m.x, m.y, m.quote, m.body, now(), m.width,
                m.height
            ],
        )?;
        Ok(self.db.last_insert_rowid())
    }

    pub fn set_mark_body(&self, id: i64, body: &str) -> Result<()> {
        self.db.execute("UPDATE mark SET body = ?2 WHERE id = ?1", params![id, body])?;
        Ok(())
    }

    pub fn remove_mark(&self, id: i64) -> Result<()> {
        self.db.execute("DELETE FROM mark WHERE id = ?1", [id])?;
        Ok(())
    }

    pub fn set_tabs(&mut self, ids: &[i64]) -> Result<()> {
        let tx = self.db.transaction()?;
        tx.execute("DELETE FROM tab", [])?;
        for (i, id) in ids.iter().enumerate() {
            tx.execute("INSERT INTO tab VALUES (?1, ?2)", params![i as i64, id])?;
        }
        Ok(tx.commit()?)
    }

    pub fn set_setting(&self, key: &str, value: &str) -> Result<()> {
        self.db.execute(
            "INSERT INTO setting VALUES (?1, ?2) ON CONFLICT (key) DO UPDATE SET value = ?2",
            [key, value],
        )?;
        Ok(())
    }
}
