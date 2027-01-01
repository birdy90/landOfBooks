//! The library database: books, places, marks, settings and groups.

use std::path::{Path, PathBuf};

use landofbooks_core::api::store::{Library, Mark, MarkKind, Spread};

/// A folder of its own for each test, removed after it.
struct Temp(PathBuf);

impl Temp {
    fn new(name: &str) -> Temp {
        let path = std::env::temp_dir().join(format!("landofbooks-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&path);
        std::fs::create_dir_all(&path).unwrap();
        Temp(path)
    }

    fn file(&self, name: &str, text: &str) -> String {
        let path = self.0.join(name);
        std::fs::write(&path, text).unwrap();
        path.to_str().unwrap().to_owned()
    }

    fn library(&self) -> Library {
        Library::open(self.0.join("library.sqlite").to_str().unwrap().to_owned()).unwrap()
    }
}

impl Drop for Temp {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn add(db: &Library, path: &str) -> i64 {
    db.add(path.to_owned(), path.as_bytes().to_vec()).unwrap().id
}

fn group_of(db: &Library, id: i64) -> String {
    let all = db.snapshot().unwrap().books.into_iter().chain(db.hidden().unwrap());
    all.into_iter().find(|b| b.id == id).unwrap().folder
}

#[test]
fn a_book_is_known_by_its_contents() {
    let dir = Temp::new("same");
    let db = dir.library();
    let first = add(&db, &dir.file("a.txt", "One and the same text."));
    let second = dir.file("b.txt", "One and the same text.");
    assert_eq!(add(&db, &second), first);
    assert_eq!(db.book_of(second.clone()).unwrap(), Some(first));
    assert_eq!(db.snapshot().unwrap().books.len(), 1);
    assert_eq!(db.snapshot().unwrap().books[0].path, second);
    assert!(db.import(dir.file("c.txt", "One and the same text."), vec![]).unwrap().is_none());
}

#[test]
fn a_removed_book_does_not_come_back_by_itself() {
    let dir = Temp::new("removed");
    let db = dir.library();
    let path = dir.file("a.txt", "Text");
    let id = add(&db, &path);
    db.remove(id).unwrap();
    assert!(db.snapshot().unwrap().books.is_empty());
    assert!(db.import(path, vec![]).unwrap().is_none());
    assert_eq!(db.hidden().unwrap().len(), 1);
    db.forget(id).unwrap();
    assert!(db.hidden().unwrap().is_empty());
}

#[test]
fn places_marks_tabs_and_settings_stay() {
    let dir = Temp::new("places");
    let id = {
        let db = dir.library();
        let id = add(&db, &dir.file("a.txt", "Text"));
        db.set_position(id, 2, 30, 0.5).unwrap();
        db.set_view(id, 1.5, Spread::Two, false, true, 0.1, 0.2).unwrap();
        let mark = Mark {
            id: 0,
            kind: MarkKind::Note,
            chapter: 1,
            offset: 5,
            end: 9,
            x: 0.0,
            y: 0.0,
            width: 0.25,
            height: 0.5,
            quote: "Text".into(),
            body: "first".into(),
        };
        let mark = db.add_mark(id, mark).unwrap();
        db.set_mark_body(mark, "second".into()).unwrap();
        db.set_title(id, "New title".into()).unwrap();
        db.set_tabs(vec![id]).unwrap();
        db.set_setting("theme".into(), "dark".into()).unwrap();
        db.set_page_count(id, "setup".into(), "1,2".into()).unwrap();
        id
    };
    let db = dir.library();
    let snapshot = db.snapshot().unwrap();
    let book = &snapshot.books[0];
    assert_eq!((book.chapter, book.offset, book.progress), (2, 30, 0.5));
    assert_eq!((book.zoom, book.spread, book.cover_alone, book.scroll), (1.5, Spread::Two, false, true));
    assert_eq!(book.title, "New title");
    assert_eq!(snapshot.tabs, vec![id]);
    assert!(snapshot.settings.iter().any(|s| s.key == "theme" && s.value == "dark"));
    let mark = &db.marks(id).unwrap()[0];
    assert_eq!((mark.body.as_str(), mark.width, mark.height), ("second", 0.25, 0.5));
    assert_eq!(db.page_count(id, "setup".into()).unwrap().as_deref(), Some("1,2"));
    db.remove_mark(db.marks(id).unwrap()[0].id).unwrap();
    assert!(db.marks(id).unwrap().is_empty());
}

#[test]
fn groups_are_listed_with_those_above_them() {
    let dir = Temp::new("groups");
    let db = dir.library();
    let id = add(&db, &dir.file("a.txt", "Text"));
    db.add_folder("Empty".into()).unwrap();
    db.set_folder(id, "Fiction/Space".into()).unwrap();
    assert_eq!(db.folders().unwrap(), ["Empty", "Fiction", "Fiction/Space"]);
    assert_eq!(group_of(&db, id), "Fiction/Space");
    assert_eq!(db.snapshot().unwrap().folders.len(), 3);
}

#[test]
fn a_group_moves_with_all_in_it() {
    let dir = Temp::new("move");
    let db = dir.library();
    let a = add(&db, &dir.file("a.txt", "A"));
    let b = add(&db, &dir.file("b.txt", "B"));
    let c = add(&db, &dir.file("c.txt", "C"));
    db.set_folder(a, "Ф".into()).unwrap();
    db.set_folder(b, "Ф/Sub".into()).unwrap();
    // A name that only begins the same is another group.
    db.set_folder(c, "Фантастика".into()).unwrap();
    db.remove(b).unwrap();

    db.move_folder("Ф".into(), "New".into()).unwrap();
    assert_eq!((group_of(&db, a), group_of(&db, b)), ("New".into(), "New/Sub".into()));
    assert_eq!(group_of(&db, c), "Фантастика");
    assert_eq!(db.folders().unwrap(), ["New", "New/Sub", "Фантастика"]);

    // Emptied into the top.
    db.move_folder("New".into(), "".into()).unwrap();
    assert_eq!((group_of(&db, a), group_of(&db, b)), ("".into(), "Sub".into()));
    assert_eq!(db.folders().unwrap(), ["Sub", "Фантастика"]);
}

#[test]
fn a_group_can_go_up_into_the_one_that_holds_it() {
    let dir = Temp::new("up");
    let db = dir.library();
    let id = add(&db, &dir.file("a.txt", "A"));
    db.set_folder(id, "x/y/y".into()).unwrap();
    db.move_folder("x/y".into(), "x".into()).unwrap();
    assert_eq!(group_of(&db, id), "x/y");
    assert_eq!(db.folders().unwrap(), ["x", "x/y"]);
}

#[test]
fn a_group_is_never_a_way_out_of_the_folder() {
    let dir = Temp::new("bad");
    let db = dir.library();
    let id = add(&db, &dir.file("a.txt", "A"));
    for bad in ["..", "a/../b", "/a", "a/", "a//b", "."] {
        assert!(db.add_folder(bad.into()).is_err(), "{bad}");
        assert!(db.set_folder(id, bad.into()).is_err(), "{bad}");
    }
    db.add_folder("a".into()).unwrap();
    assert!(db.move_folder("a".into(), "a/b".into()).is_err());
    assert!(db.move_folder("".into(), "b".into()).is_err());
}

#[test]
fn reset_ends_all_grouping() {
    let dir = Temp::new("reset");
    let db = dir.library();
    let id = add(&db, &dir.file("a.txt", "A"));
    db.set_folder(id, "a/b".into()).unwrap();
    db.drop_folders(vec!["a/b".into()]).unwrap();
    assert_eq!(db.folders().unwrap(), ["a"]);
    db.reset_folders().unwrap();
    assert!(db.folders().unwrap().is_empty());
    assert_eq!(group_of(&db, id), "");
}

#[test]
fn a_library_from_before_groups_keeps_its_books() {
    let dir = Temp::new("old");
    let path = dir.0.join("library.sqlite");
    let id = {
        let db = dir.library();
        add(&db, &dir.file("a.txt", "A"))
    };
    // Back to the schema of the release before.
    let old = rusqlite::Connection::open(&path).unwrap();
    old.execute_batch(
        "ALTER TABLE book DROP COLUMN folder; DROP TABLE folder;
         ALTER TABLE mark DROP COLUMN width; ALTER TABLE mark DROP COLUMN height;
         PRAGMA user_version = 9;",
    )
    .unwrap();
    drop(old);
    let db = dir.library();
    assert_eq!(db.snapshot().unwrap().books[0].id, id);
    assert_eq!(group_of(&db, id), "");
}

#[test]
fn a_missing_file_is_found_again_and_replaced() {
    let dir = Temp::new("locate");
    let db = dir.library();
    let id = add(&db, &dir.file("a.txt", "A"));
    let moved = dir.file("moved.txt", "A");
    assert!(db.locate(id, moved.clone(), vec![]).unwrap());
    let other = dir.file("other.txt", "B");
    assert!(!db.locate(id, other.clone(), vec![]).unwrap());
    db.replace(id, other.clone(), vec![]).unwrap();
    assert_eq!(db.book_of(other).unwrap(), Some(id));
    assert!(Path::new(&moved).exists());
}
