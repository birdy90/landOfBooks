import '../reader/reader.dart';
import 'app_model.dart';

/// Tabs live on the left or on the right of the title bar. With tabs on both sides the
/// window is split, and each half shows one tab of its side.
class Sides {
  /// The tab each side showed last: left, right.
  final _front = <BookTab?>[null, null];

  /// The side the user was on, where the next book opens.
  bool isRightLast = false;

  /// The width of the left half, as a share of the window.
  double share = .5;

  static int _index(bool isRight) => isRight ? 1 : 0;

  void show(BookTab tab) {
    _front[_index(tab.isRight)] = tab;
    isRightLast = tab.isRight;
  }

  /// The tab a side shows, or null when the side is empty.
  BookTab? front(List<BookTab> tabs, {required bool isRight}) {
    final kept = _front[_index(isRight)];
    if (kept != null && kept.isRight == isRight && tabs.contains(kept)) return kept;
    return tabs.where((t) => t.isRight == isRight).lastOrNull;
  }

  /// What is on screen, from left to right. Nothing while the gallery is shown.
  List<BookTab> visible(List<BookTab> tabs, BookTab? active) {
    if (active == null) return const [];
    final other = front(tabs, isRight: !active.isRight);
    if (other == null) return [active];
    return active.isRight ? [other, active] : [active, other];
  }
}

/// What is kept about the sides between launches, next to the list of books of the tabs:
/// `side,isFront` for each tab, and `,chapter,offset` for a second view of a book.
String writeLayout(Iterable<BookTab> tabs, Sides sides) {
  final all = tabs.toList();
  return [
    for (final t in all)
      if (t.entry.id > 0)
        [
          t.isRight ? 1 : 0,
          sides.front(all, isRight: t.isRight) == t ? 1 : 0,
          if (t.own case final place?) ...[place.chapter, place.offset],
        ].join(','),
  ].join(';');
}

void readLayout(String text, List<BookTab> tabs, Sides sides) {
  final parts = text.split(';');
  if (parts.length != tabs.length) return;
  for (final (i, part) in parts.indexed) {
    final numbers = part.split(',').map(int.tryParse).toList();
    final tab = tabs[i];
    if (numbers case [final side?, final isFront?, ...]) {
      tab.isRight = side == 1;
      if (isFront == 1) sides.show(tab);
    }
    if (numbers case [_, _, final chapter?, final offset?]) {
      final Place place = (chapter: chapter, offset: offset);
      tab.own = place;
    }
  }
}
