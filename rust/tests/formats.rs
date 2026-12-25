//! Telling formats apart and reading the books of the samples.

use std::path::{Path, PathBuf};

use landofbooks_core::api::books::PagedBook;
use landofbooks_core::format::{detect, fingerprint, Format};
use landofbooks_core::{cover, epub::EpubBook, fb2::Fb2Book, hyphen, plain, words};

fn sample(name: &str) -> String {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../samples").join(name).to_str().unwrap().into()
}

fn made(name: &str, bytes: &[u8]) -> String {
    let dir: PathBuf =
        std::env::temp_dir().join(format!("landofbooks-formats-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let path = dir.join(name);
    std::fs::write(&path, bytes).unwrap();
    path.to_str().unwrap().into()
}

#[test]
fn the_contents_tell_the_format() {
    assert_eq!(detect(&sample("style-check.epub")).unwrap(), Format::Epub);
    assert_eq!(detect(&sample("notes-check.fb2")).unwrap(), Format::Fb2);
    assert_eq!(detect(&sample("locked-check.pdf")).unwrap(), Format::Pdf);
    assert_eq!(detect(&made("a.bin", b"{\\rtf1 hello}")).unwrap(), Format::Rtf);
    assert_eq!(detect(&made("a.txt", b"hello")).unwrap(), Format::Txt);
    assert_eq!(detect(&made("a.djv", b"AT&TFORM....")).unwrap(), Format::Djvu);
    assert!(detect(&made("empty.txt", b"")).is_err());
    assert!(detect(&made("a.unknown", b"hello")).is_err());
}

#[test]
fn a_fingerprint_follows_the_contents() {
    let a = fingerprint(&made("one.txt", b"abc")).unwrap();
    assert_eq!(a, fingerprint(&made("two.txt", b"abc")).unwrap());
    assert_ne!(a, fingerprint(&made("three.txt", b"abd")).unwrap());
}

#[test]
fn the_samples_open() {
    assert!(!EpubBook::open(&sample("style-check.epub")).unwrap().title().is_empty());
    EpubBook::open(&sample("fixed-check.epub")).unwrap();
    Fb2Book::open(&sample("notes-check.fb2")).unwrap();
    assert!(Fb2Book::parse(b"<html/>").is_err());
}

#[test]
fn plain_text_and_rtf_become_books() {
    let text = made("story.txt", "First line.\n\nSecond <line> & more.".as_bytes());
    assert!(!plain::open(&text, Format::Txt).unwrap().chapters.is_empty());
    let rtf = made("story.rtf", b"{\\rtf1 One\\par Two}");
    assert!(!plain::open(&rtf, Format::Rtf).unwrap().chapters.is_empty());
}

#[test]
fn a_title_comes_from_the_file_name_when_the_book_has_none() {
    let meta = cover::read_meta(&made("My_first__book.txt", b"Text")).unwrap();
    assert_eq!(meta.title, "My first book");
    assert_eq!(meta.author, "");
}

#[test]
fn search_finds_forms_of_a_word() {
    assert_eq!(words::find("Замок. У замка.", "замок").len(), 2);
    assert_eq!(words::find("Ёлка", "елка"), vec![(0, 4)]);
    assert!(words::find("nothing here", "absent").is_empty());
}

#[test]
fn hyphens_go_in_and_out() {
    let text = "hyphenation переносы";
    let soft = hyphen::hyphenate(text);
    assert!(soft.len() > text.len());
    assert_eq!(hyphen::strip_soft_hyphens(&soft), text);
}

#[test]
fn a_zip_of_pictures_is_a_comic_with_its_pages() {
    use std::io::Write;
    let mut picture = std::io::Cursor::new(Vec::new());
    image::RgbImage::new(40, 60).write_to(&mut picture, image::ImageFormat::Png).unwrap();
    let mut archive = zip::ZipWriter::new(std::io::Cursor::new(Vec::new()));
    for name in ["2.png", "1.png"] {
        archive.start_file(name, zip::write::SimpleFileOptions::default()).unwrap();
        archive.write_all(picture.get_ref()).unwrap();
    }
    let path = made("comic.cbz", &archive.finish().unwrap().into_inner());
    assert_eq!(detect(&path).unwrap(), Format::Cbz);
    let book = PagedBook::open(path.clone(), None).ok().expect("the comic opens");
    assert_eq!(book.pages().len(), 2);
    let out = made("cover.jpg", b"");
    assert!(cover::write_cover(&path, &out).unwrap());
}

/// PDFium is looked for next to the program, so the test puts it there.
#[cfg(target_os = "macos")]
#[test]
fn a_locked_pdf_opens_with_its_password_only() {
    let exe = std::env::current_exe().unwrap();
    let beside = exe.ancestors().nth(2).unwrap().join("Frameworks");
    std::fs::create_dir_all(&beside).unwrap();
    let pdfium = Path::new(env!("CARGO_MANIFEST_DIR")).join("../vendor/pdfium/libpdfium.dylib");
    std::fs::copy(pdfium, beside.join("libpdfium.dylib")).unwrap();
    let path = sample("locked-check.pdf");
    assert!(PagedBook::open(path.clone(), None).is_err());
    assert!(PagedBook::open(path.clone(), Some("wrong".into())).is_err());
    let book = PagedBook::open(path, Some("book".into())).ok().expect("the password is right");
    assert!(!book.pages().is_empty());
    assert!(book.render(0, 200).is_ok());
}
