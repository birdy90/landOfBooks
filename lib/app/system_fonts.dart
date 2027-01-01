import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core/native.dart';
import '../reader/typefaces.dart';
import '../ui/controls.dart';
import '../ui/tokens.dart';

/// The row for a face of the computer: a button that unfolds the list of them.
class SystemFonts extends StatefulWidget {
  const SystemFonts({super.key, required this.value, required this.row, required this.onPick});
  final Typeface value;

  /// A title and its control, as the other settings are set.
  final Widget Function(String title, Widget control) row;
  final ValueChanged<Typeface> onPick;

  @override
  State<SystemFonts> createState() => _SystemFontsState();
}

class _SystemFontsState extends State<SystemFonts> {
  static const _rowHeight = 26.0;

  /// Asked for when the list is opened; null while it is closed.
  Future<List<String>>? _families;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context), value = widget.value;
    final isSystem = !Typeface.values.contains(value);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        widget.row(
          'Font from This Computer',
          TextButton(
            isSystem ? value.label : 'Choose…',
            onTap: () => setState(
              () => _families = _families == null ? Native.fontFamilies() : null,
            ),
          ),
        ),
        if (_families case final families?)
          SizedBox(
            height: _rowHeight * 6,
            child: FutureBuilder(
              future: families,
              builder: (context, found) {
                final names = found.data ?? const <String>[];
                return ListView.builder(
                  itemCount: names.length,
                  itemExtent: _rowHeight,
                  itemBuilder: (context, i) => Semantics(
                    button: true,
                    selected: names[i] == value.family,
                    child: Hover(
                      builder: (context, over) => GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => widget.onPick(Typeface.system(names[i])),
                        child: Container(
                          alignment: Alignment.centerLeft,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          decoration: BoxDecoration(
                            color: names[i] == value.family
                                ? p.tab
                                : over
                                ? p.ink.withValues(alpha: .07)
                                : null,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            names[i],
                            maxLines: 1,
                            style: TextStyle(fontFamily: names[i], fontSize: 13),
                          ),
                        ),
                      ),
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
