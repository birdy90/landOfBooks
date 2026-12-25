use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard};

use anyhow::{bail, Result};
use flutter_rust_bridge::frb;

use crate::guard::ReadGuard;
pub use crate::store::{Book, Cover, Mark, MarkKind, Setting, Snapshot, Spread};

#[frb(opaque)]
pub struct Library {
    store: Mutex<crate::store::Store>,
    /// Holds the marks of files being read, see `guard`.
    marks: PathBuf,
}

impl Library {
    pub fn open(path: String) -> Result<Library> {
        let store = Mutex::new(crate::store::Store::open(&path)?);
        crate::panic_log::keep_in(PathBuf::from(&path).with_file_name("panic.log"));
        let marks = PathBuf::from(path).with_file_name("reading");
        Ok(Library { store, marks })
    }

    fn db(&self) -> MutexGuard<'_, crate::store::Store> {
        self.store.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn snapshot(&self) -> Result<Snapshot> {
        self.db().snapshot()
    }

    /// Adds a file, or finds the book it already is, and moves it to the front.
    pub fn add(&self, path: String, bookmark: Vec<u8>) -> Result<Book> {
        // Reading the file can be slow, so do it without holding the database.
        let print = crate::format::fingerprint(&path)?;
        let known = self.db().find(&print)?;
        let id = match known {
            Some(id) => {
                self.db().set_file(id, &path, &bookmark)?;
                id
            }
            None => {
                let meta = crate::cover::read_meta(&path)?;
                self.db().insert(&meta, &path, &bookmark)?
            }
        };
        let db = self.db();
        db.touch(id)?;
        db.book(id)
    }

    /// Adds a file that was found in the books folder. None when the library has the book
    /// already, also one that was removed from the gallery: it must not come back.
    pub fn import(&self, path: String, bookmark: Vec<u8>) -> Result<Option<Book>> {
        let print = crate::format::fingerprint(&path)?;
        if self.db().find(&print)?.is_some() {
            return Ok(None);
        }
        let mark = ReadGuard::set(&self.marks, &print);
        // A file the app died on comes in under its name, to be opened by hand.
        let meta = match mark {
            Some(_) => crate::cover::read_meta(&path)?,
            None => crate::cover::unread_meta(&path)?,
        };
        let db = self.db();
        // It may have been opened meanwhile.
        if db.find(&print)?.is_some() {
            return Ok(None);
        }
        let id = db.insert(&meta, &path, &bookmark)?;
        if mark.is_none() {
            db.set_cover(id, Cover::Absent)?;
        }
        Ok(Some(db.book(id)?))
    }

    /// Before a book is opened at launch. `false` when the app died the last time it did
    /// that: then this launch stays in the gallery, and the next one tries again.
    pub fn begin_restore(&self, id: i64) -> bool {
        let mark = self.marks.join(format!("open-{id}"));
        if mark.exists() {
            let _ = std::fs::remove_file(mark);
            return false;
        }
        crate::guard::put(&mark);
        true
    }

    /// The book that was opened at launch has been on screen without harm.
    pub fn end_restore(&self, id: i64) {
        crate::guard::take(&self.marks.join(format!("open-{id}")));
    }

    /// To be called when the user quits, so that work cut short by it is not taken for
    /// a file that crashed the app.
    pub fn release_marks(&self) {
        crate::guard::take_all();
    }

    pub fn hidden(&self) -> Result<Vec<Book>> {
        self.db().hidden()
    }

    pub fn forget(&self, id: i64) -> Result<()> {
        self.db().forget(id)
    }

    /// Points a book at a file with other contents, such as a newer edition. Its place,
    /// bookmarks and notes stay.
    pub fn replace(&self, id: i64, path: String, bookmark: Vec<u8>) -> Result<()> {
        let meta = crate::cover::read_meta(&path)?;
        let db = self.db();
        if db.find(&meta.fingerprint)?.is_some_and(|other| other != id) {
            bail!("That file is already another book of the library.");
        }
        if db.book(id)?.format != meta.format.name() {
            bail!("That file is of another format.");
        }
        db.set_fingerprint(id, &meta.fingerprint)?;
        db.set_file(id, &path, &bookmark)
    }

    /// Points a missing book at its file again. `false` if that is another book.
    pub fn locate(&self, id: i64, path: String, bookmark: Vec<u8>) -> Result<bool> {
        let print = crate::format::fingerprint(&path)?;
        if self.db().find(&print)? != Some(id) {
            return Ok(false);
        }
        self.db().set_file(id, &path, &bookmark)?;
        Ok(true)
    }

    pub fn bookmark(&self, id: i64) -> Result<Vec<u8>> {
        self.db().bookmark(id)
    }

    pub fn set_file(&self, id: i64, path: String, bookmark: Vec<u8>) -> Result<()> {
        self.db().set_file(id, &path, &bookmark)
    }

    pub fn touch(&self, id: i64) -> Result<()> {
        self.db().touch(id)
    }

    /// Takes a book out of the gallery. Its file is not touched.
    pub fn remove(&self, id: i64) -> Result<()> {
        self.db().remove(id)
    }

    /// Makes the thumbnail of a book and remembers whether it has one.
    pub fn make_cover(&self, id: i64, path: String, out: String) -> Result<bool> {
        let made = match ReadGuard::set(&self.marks, &crate::format::fingerprint(&path)?) {
            Some(_mark) => crate::cover::write_cover(&path, &out),
            // The app died on this file before.
            None => Ok(false),
        };
        // A book that cannot be drawn should not be tried at every launch.
        let cover = if matches!(made, Ok(true)) { Cover::Made } else { Cover::Absent };
        self.db().set_cover(id, cover)?;
        match made {
            Ok(made) => Ok(made),
            Err(e) => bail!("cover of {path}: {e}"),
        }
    }

    pub fn set_jumps(&self, id: i64, jumps: String) -> Result<()> {
        self.db().set_jumps(id, &jumps)
    }

    pub fn set_title(&self, id: i64, title: String) -> Result<()> {
        self.db().set_title(id, &title)
    }

    pub fn set_cover_color(&self, id: i64, color: u8) -> Result<()> {
        self.db().set_cover_color(id, color)
    }

    /// Makes the cover of a book from a picture the user chose.
    pub fn set_custom_cover(&self, id: i64, image: String, out: String) -> Result<()> {
        crate::cover::write_picture(&image, &out)?;
        self.db().set_cover(id, Cover::Chosen)
    }

    /// Forgets a chosen picture, so that the book's own cover is made again.
    pub fn reset_cover(&self, id: i64) -> Result<()> {
        self.db().set_cover(id, Cover::NotMade)
    }

    pub fn set_reading_mode(&self, id: i64, crop: bool, reflow: bool) -> Result<()> {
        self.db().set_reading_mode(id, crop, reflow)
    }

    pub fn set_position(&self, id: i64, chapter: u32, offset: u32, progress: f64) -> Result<()> {
        self.db().set_position(id, chapter, offset, progress)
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
        self.db().set_view(id, zoom, spread, cover_alone, scroll, pan_x, pan_y)
    }

    /// Page counts saved for a book and a text setup, as Flutter wrote them.
    pub fn page_count(&self, id: i64, setup: String) -> Result<Option<String>> {
        self.db().page_count(id, &setup)
    }

    pub fn set_page_count(&self, id: i64, setup: String, pages: String) -> Result<()> {
        self.db().set_page_count(id, &setup, &pages)
    }

    pub fn marks(&self, book: i64) -> Result<Vec<Mark>> {
        self.db().marks(book)
    }

    pub fn add_mark(&self, book: i64, mark: Mark) -> Result<i64> {
        self.db().add_mark(book, &mark)
    }

    pub fn set_mark_body(&self, id: i64, body: String) -> Result<()> {
        self.db().set_mark_body(id, &body)
    }

    pub fn remove_mark(&self, id: i64) -> Result<()> {
        self.db().remove_mark(id)
    }

    /// The book that a file is, if the library has it.
    pub fn book_of(&self, path: String) -> Result<Option<i64>> {
        let print = crate::format::fingerprint(&path)?;
        self.db().find(&print)
    }

    pub fn folders(&self) -> Result<Vec<String>> {
        self.db().folders()
    }

    pub fn add_folder(&self, path: String) -> Result<()> {
        self.db().add_folder(&path)
    }

    pub fn set_folder(&self, id: i64, path: String) -> Result<()> {
        self.db().set_folder(id, &path)
    }

    pub fn move_folder(&self, from: String, to: String) -> Result<()> {
        self.db().move_folder(&from, &to)
    }

    pub fn drop_folders(&self, paths: Vec<String>) -> Result<()> {
        self.db().drop_folders(&paths)
    }

    pub fn reset_folders(&self) -> Result<()> {
        self.db().reset_folders()
    }

    pub fn set_tabs(&self, ids: Vec<i64>) -> Result<()> {
        self.db().set_tabs(&ids)
    }

    pub fn set_setting(&self, key: String, value: String) -> Result<()> {
        self.db().set_setting(&key, &value)
    }
}
