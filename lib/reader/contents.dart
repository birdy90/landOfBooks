import 'package:flutter/widgets.dart';

import '../ui/controls.dart';
import '../ui/tokens.dart';
import 'reader.dart';

/// The chapters. The current one is highlighted.
class Contents extends StatelessWidget {
  const Contents(this.reader, {super.key});
  final Reader reader;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return FutureBuilder(
      key: ObjectKey(reader),
      future: reader.headings,
      builder: (context, loaded) {
        if (!loaded.hasData && !loaded.hasError) return const SizedBox();
        final items = loaded.data ?? const <Heading>[];
        if (items.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'This book has no table of contents.',
                textAlign: TextAlign.center,
                style: TextStyle(color: p.quiet, height: 1.35),
              ),
            ),
          );
        }
        return _List(reader, items);
      },
    );
  }
}

class _List extends StatefulWidget {
  const _List(this.reader, this.items);
  final Reader reader;
  final List<Heading> items;

  @override
  State<_List> createState() => _ListState();
}

class _ListState extends State<_List> {
  static const _rowHeight = 30.0;
  late final _scroll = ScrollController(
    initialScrollOffset: ((_current - 6) * _rowHeight).clamp(0, double.infinity),
  );

  int get _current => widget.reader.currentHeading;
  int _last = -1;

  /// Keeps the current chapter in sight when the reader moves on.
  void _follow(int current) {
    if (current == _last) return;
    _last = current;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || current < 0) return;
      final at = _scroll.position, top = current * _rowHeight;
      if (top >= at.pixels && top + _rowHeight * 2 <= at.pixels + at.viewportDimension) return;
      final to = (top - at.viewportDimension / 3).clamp(0.0, at.maxScrollExtent);
      if (Motion.isReduced) return _scroll.jumpTo(to);
      _scroll.animateTo(to, duration: Motion.move, curve: Motion.curve);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.reader,
    builder: (context, _) {
      final current = _current;
      _follow(current);
      return ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.symmetric(vertical: 10),
        itemExtent: _rowHeight,
        itemCount: widget.items.length,
        itemBuilder: (context, i) => _row(context, i, i == current),
      );
    },
  );

  Widget _row(BuildContext context, int index, bool isCurrent) {
    final p = Palette.of(context);
    final item = widget.items[index];
    final page = widget.reader.headingPage(index);
    return Hover(
      builder: (context, over) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: page == null ? null : () => widget.reader.goToHeading(index),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
          padding: EdgeInsets.only(left: 10 + 14.0 * item.depth.clamp(0, 6), right: 10),
          decoration: BoxDecoration(
            color: isCurrent
                ? p.tab
                : over && page != null
                ? p.hover
                : null,
            borderRadius: BorderRadius.circular(Sizes.radius),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: item.depth == 0 ? FontWeight.w500 : FontWeight.w400,
                    color: isCurrent || item.depth == 0 ? p.ink : p.quiet,
                  ),
                ),
              ),
              if (page != null) ...[
                const SizedBox(width: 10),
                Text('${page + 1}', style: TextStyle(fontSize: 11, color: p.faint)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
