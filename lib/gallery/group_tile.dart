part of 'gallery.dart';

/// A group among the books: a pile of its first covers, and how much is in it.
class GroupTile extends StatelessWidget {
  const GroupTile(this.app, this.group, this.count, this.covers, {super.key});
  final AppModel app;
  final String group;

  /// Books in it and below.
  final int count;

  /// The first of them, at most [_Pile.depth].
  final List<Entry> covers;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final below = app.groupsIn(group).length;
    final inside = [
      if (count > 0 || below == 0) count == 1 ? '1 book' : '$count books',
      if (below > 0) below == 1 ? '1 group' : '$below groups',
    ].join(', ');
    Widget tile(bool isOver) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Hover(
              builder: (context, over) => _Scaled(
                app.galleryScale,
                child: _Pile(app, covers, isLit: isOver, isOver: over),
              ),
            ),
          ),
        ),
        SizedBox(
          height: Gallery._below(context),
          child: Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    GlyphIcon(Glyph.folder, color: p.quiet, size: 13),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        nameOfGroup(group),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: p.ink,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                SizedBox(
                  height: Gallery._line(context),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          inside,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: p.faint),
                        ),
                      ),
                      MenuButton(onOpen: (at) => showGroupMenu(app, group, at)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    return Semantics(
      button: true,
      label: 'Group ${nameOfGroup(group)}',
      child: DropIntoGroup(
        app,
        group,
        builder: (isOver) => Carried(
          app,
          group,
          picture: _Pile(app, covers),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => app.openShelf(group),
            onSecondaryTapUp: (d) => showGroupMenu(app, group, d.globalPosition),
            child: tile(isOver),
          ),
        ),
      ),
    );
  }
}

/// Covers lying on one another, the size of one cover together: as many as there are
/// books, up to [depth]. A group with no books is one blank sheet.
class _Pile extends StatelessWidget {
  const _Pile(this.app, this.covers, {this.isLit = false, this.isOver = false});
  final AppModel app;
  final List<Entry> covers;

  /// Something is about to be dropped on it.
  final bool isLit;
  final bool isOver;

  static const depth = 3;
  static const _step = 8.0;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    const width = Sizes.coverWidth, height = Sizes.coverWidth / Sizes.coverRatio;
    final sheets = covers.length.clamp(1, depth);
    final inset = _step * (sheets - 1);
    final radius = BorderRadius.circular(4);
    Widget sheet(int i) => Positioned(
      left: _step * i,
      bottom: _step * i,
      width: width - inset,
      height: height - inset,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(
            color: isLit ? p.accent : p.line,
            width: isLit ? 2 : 1,
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            color: Color.alphaBlend(p.ink.withValues(alpha: .05 + .03 * i), p.page),
            boxShadow: [
              BoxShadow(color: p.shadow, blurRadius: isOver && i == 0 ? 12 : 5, offset: const Offset(1, 2)),
            ],
          ),
          child: i < covers.length
              ? ClipRRect(
                  borderRadius: radius,
                  child: FittedBox(
                    fit: BoxFit.cover,
                    clipBehavior: Clip.hardEdge,
                    child: BookCover(app, covers[i]),
                  ),
                )
              : null,
        ),
      ),
    );
    return SizedBox(
      width: width,
      height: height,
      child: Stack(children: [for (var i = sheets - 1; i >= 0; i--) sheet(i)]),
    );
  }
}
