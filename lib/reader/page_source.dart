import 'dart:ffi';
import 'dart:ui' as ui;

import '../core/rust/api/books.dart';
import '../core/rust/epub.dart' show Target;
import '../core/rust/page.dart';

/// Copies the pixels to the engine and frees them.
ui.Image toImage(Picture picture) {
  final p = picture.info();
  try {
    return ui.decodeImageFromPixelsSync(
      Pointer<Uint8>.fromAddress(p.address).asTypedList(p.length),
      p.width,
      p.height,
      p.bgra ? ui.PixelFormat.bgra8888 : ui.PixelFormat.rgba8888,
    );
  } finally {
    picture.dispose();
  }
}

/// A place on a page that leads somewhere. [area] is in shares of the page.
typedef PageLink = ({ui.Rect area, String href});

/// Where the pages of a book come from when they have a size of their own.
abstract class PageSource {
  List<PageSize> get sizes;

  /// The part of the original page that is shown, in shares of it.
  ui.Rect window(int page) => const ui.Rect.fromLTWH(0, 0, 1, 1);

  /// The whole page, [width] physical pixels wide.
  Future<ui.Image> render(int page, int width);

  /// A part of the page as it would be at [width].
  Future<ui.Image> renderPart(int page, int width, Part area);
  Future<List<Word>> words(int page);
  Future<List<OutlineItem>> outline();
  Future<bool> hasText() async => false;
  Future<List<PageLink>> links(int page) async => const [];

  /// Where a link on a page leads.
  Target? target(int page, String href) => null;
  void dispose();
}

/// PDF and DjVu.
class FilePages extends PageSource {
  FilePages(this._book) : sizes = _book.pages();

  static Future<FilePages> open(String path, String? password) async =>
      FilePages(await PagedBook.open(path: path, password: password));

  final PagedBook _book;
  @override
  final List<PageSize> sizes;

  @override
  Future<ui.Image> render(int page, int width) async =>
      toImage(await _book.render(page: page, width: width));
  @override
  Future<ui.Image> renderPart(int page, int width, Part area) async =>
      toImage(await _book.renderPart(page: page, width: width, area: area));
  @override
  Future<List<Word>> words(int page) => _book.words(page: page);
  @override
  Future<List<OutlineItem>> outline() => _book.outline();
  @override
  Future<bool> hasText() => _book.hasText();
  @override
  void dispose() => _book.dispose();
}
