import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The faces offered for reading: a few chosen ones, which all have Cyrillic and italics,
/// and any family installed on the computer.
@immutable
final class Typeface {
  const Typeface._(this.name, this.label, this.family, {this.isVariable = false});

  /// An installed family. A letter it lacks is taken from another one.
  const Typeface.system(String family) : this._('$_system$family', family, family);

  /// The book's own fonts, or Literata.
  static const original = Typeface._('original', 'Original', 'Literata', isVariable: true);
  static const literata = Typeface._('literata', 'Literata', 'Literata', isVariable: true);
  static const newYork = Typeface._('newYork', 'New York', 'New York', isVariable: true);
  static const sanFrancisco = Typeface._('sanFrancisco', 'SF Pro', '.AppleSystemUIFont');


  /// Letters with heavy bottoms, for readers with dyslexia. Comes with the app.
  static const openDyslexic = Typeface._('openDyslexic', 'OpenDyslexic', 'OpenDyslexic');

  /// New York and SF Pro are faces of macOS only.
  static final values = [
    original,
    literata,
    if (Platform.isMacOS) ...[newYork, sanFrancisco],
    openDyslexic,
  ];
  static const _system = 'system:';

  /// As saved in the settings.
  final String name;
  final String label;
  final String family;

  /// Flutter sets the weight and optical size of the system's own face by itself.
  final bool isVariable;

  static Typeface named(String? name) => name != null && name.startsWith(_system)
      ? Typeface.system(name.substring(_system.length))
      : values.firstWhere((t) => t.name == name, orElse: () => original);

  @override
  bool operator ==(Object other) => other is Typeface && other.name == name;

  @override
  int get hashCode => name.hashCode;

  List<FontVariation>? variations(double size, double weight) => isVariable
      ? [FontVariation('opsz', size.clamp(7, 72)), FontVariation('wght', weight.clamp(200, 900))]
      : null;

  static final _loading = <Typeface, Future<void>>{};

  /// Must be done before the first text in this face. Literata comes with the app and is
  /// always there; New York belongs to macOS but cannot be found by its name.
  Future<void> load() => _loading[this] ??= _load();

  Future<void> _load() async {
    if (this != newYork) return;
    Future<ByteData> read(String name) async =>
        ByteData.sublistView(await File('/System/Library/Fonts/$name.ttf').readAsBytes());
    try {
      await (FontLoader(family)
            ..addFont(read('NewYork'))
            ..addFont(read('NewYorkItalic')))
          .load();
    } catch (_) {
      // Text falls back to the system face.
    }
  }
}
