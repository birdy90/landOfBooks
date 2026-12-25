import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/rust/store.dart' show Mark;
import '../reader/contents.dart';
import '../reader/reader.dart';
import '../ui/controls.dart';
import '../ui/tokens.dart';
import 'app_model.dart';
import '../ui/platform.dart';

/// Next to the page: chapters, bookmarks, notes and search.
class Sidebar extends StatelessWidget {
  const Sidebar(this.app, this.reader, this.panel, {super.key});
  final AppModel app;
  final Reader reader;
  final SidePanel panel;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      width: Sizes.sidebarWidth,
      decoration: BoxDecoration(
        color: p.chrome,
        border: Border(right: BorderSide(color: p.line, width: .5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Segments(
              values: SidePanel.values,
              value: panel,
              isFitted: true,
              height: 32,
              label: (v) => const ['Contents', 'Bookmarks', 'Notes', 'Search'][v.index],
              onPick: app.showPanel,
            ),
          ),
          Expanded(
            child: switch (panel) {
              SidePanel.contents => Contents(reader),
              SidePanel.bookmarks => _Marks(app, reader, MarkKind.bookmark),
              SidePanel.notes => _Marks(app, reader, MarkKind.note),
              SidePanel.search => _Search(app, reader),
            },
          ),
        ],
      ),
    );
  }
}

Widget _empty(BuildContext context, String text) => Padding(
  padding: const EdgeInsets.all(24),
  child: Text(
    text,
    textAlign: TextAlign.center,
    style: TextStyle(color: Palette.of(context).quiet, height: 1.35),
  ),
);

/// A row of a list that can be clicked.
class _Item extends StatelessWidget {
  const _Item({required this.onTap, required this.child, this.action});
  final VoidCallback onTap;
  final Widget child;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Hover(
      builder: (context, over) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
          padding: const EdgeInsets.fromLTRB(10, 7, 6, 7),
          decoration: BoxDecoration(
            color: over ? p.hover : null,
            borderRadius: BorderRadius.circular(Sizes.radius),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: child),
              if (action != null)
                Opacity(opacity: over ? 1 : 0, child: action!),
            ],
          ),
        ),
      ),
    );
  }
}

/// The bookmarks or the notes of a book.
class _Marks extends StatelessWidget {
  const _Marks(this.app, this.reader, this.kind);
  final AppModel app;
  final Reader reader;
  final MarkKind kind;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: reader,
    builder: (context, _) {
      final p = Palette.of(context);
      final marks = [
        for (final m in reader.marks)
          if (m.kind == kind) m,
      ];
      if (marks.isEmpty) {
        return _empty(
          context,
          kind == MarkKind.bookmark
              ? 'No bookmarks yet. Add one with ${shortcut('D')} or the button over the page.'
              : 'No notes yet. Add one with ${shortcut('N', shift: true)} or the button over the page.',
        );
      }
      return ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: 10),
        itemCount: marks.length,
        itemBuilder: (context, i) => _row(p, marks[i]),
      );
    },
  );

  Widget _row(Palette p, Mark m) {
    final page = reader.pageOfMark(m);
    final main = m.body.isNotEmpty
        ? m.body
        : m.quote.isNotEmpty
        ? m.quote
        : kind == MarkKind.note
        ? 'Empty note'
        : 'Bookmark';
    return _Item(
      onTap: () {
        reader.goToMark(m);
        if (kind == MarkKind.note) app.openMark(m);
      },
      action: IconButton(
        Glyph.close,
        label: 'Remove',
        size: const Size(22, 20),
        iconSize: 9,
        onTap: () => unawaited(app.removeMark(m)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            main,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, height: 1.3, color: p.ink),
          ),
          if (m.body.isNotEmpty && m.quote.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              '“${m.quote}”',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: p.quiet),
            ),
          ],
          if (page != null) ...[
            const SizedBox(height: 2),
            Text('Page ${page + 1}', style: TextStyle(fontSize: 11, color: p.faint)),
          ],
        ],
      ),
    );
  }
}

/// Words in the whole book. The results come in while the book is read through.
class _Search extends StatefulWidget {
  const _Search(this.app, this.reader);
  final AppModel app;
  final Reader reader;

  @override
  State<_Search> createState() => _SearchState();
}

class _SearchState extends State<_Search> {
  /// What was last looked for, per book, so that the sidebar comes back as it was.
  static final _last = Expando<String>();

  final _hits = <SearchHit>[];
  StreamSubscription<SearchStep>? _running;
  Timer? _soon;
  String _wanted = '';
  double _done = 0;
  int _chosen = -1;

  @override
  void initState() {
    super.initState();
    _wanted = _last[widget.reader] ?? '';
    if (_wanted.isNotEmpty) _start();
  }

  void _typed(String text) {
    _soon?.cancel();
    _running?.cancel();
    _last[widget.reader] = _wanted = text.trim();
    widget.reader.clearFound();
    setState(() {
      _hits.clear();
      _done = 0;
      _chosen = -1;
    });
    // Not for every letter.
    _soon = Timer(const Duration(milliseconds: 300), _start);
  }

  void _start() {
    _running?.cancel();
    _hits.clear();
    _done = 0;
    if (_wanted.length < 2) return;
    _running = widget.reader
        .search(_wanted)
        .listen(
          (step) => setState(() {
            _hits.addAll(step.hits);
            _done = step.done;
          }),
          onDone: () => setState(() => _done = 1),
        );
  }

  void _show(int i) {
    if (_hits.isEmpty) return;
    setState(() => _chosen = i % _hits.length);
    widget.reader.showHit(_hits[_chosen]);
  }

  @override
  void dispose() {
    _soon?.cancel();
    _running?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final found = _hits.length >= Reader.maxHits ? '${_hits.length}+' : '${_hits.length}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
          child: Field(
            hint: 'Search in the book',
            focus: widget.app.findFocus,
            initial: _wanted,
            autofocus: widget.app.searchTakesKeys,
            onTyping: widget.app.setTyping,
            onChanged: _typed,
            // Return goes on to the next one.
            onSubmitted: (_) {
              _show(_chosen + 1);
              widget.app.findFocus.requestFocus();
            },
            onEscape: () {
              widget.app.findFocus.unfocus();
              widget.app.showPanel(null);
            },
          ),
        ),
        if (_wanted.length >= 2)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Text(
              _done < 1
                  ? 'Searching… ${(_done * 100).round()}%  ·  $found'
                  : _hits.isEmpty
                  ? 'Nothing found'
                  : '$found found',
              style: TextStyle(fontSize: 11, color: p.faint),
            ),
          ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 6),
            itemCount: _hits.length,
            itemBuilder: (context, i) {
              final hit = _hits[i];
              return Container(
                color: i == _chosen ? p.hover : null,
                child: _Item(
                  onTap: () => _show(i),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: '…${hit.before}'),
                        TextSpan(
                          text: hit.match,
                          style: TextStyle(fontWeight: FontWeight.w700, color: p.ink),
                        ),
                        TextSpan(text: '${hit.after}…'),
                      ],
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, height: 1.3, color: p.quiet),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
