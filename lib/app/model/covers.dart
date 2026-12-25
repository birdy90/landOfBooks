part of '../app_model.dart';

/// Titles and covers: changing them, and making the missing ones.
mixin _Covers on _Model, _Settings {
  void edit(Entry? entry) {
    editing = entry;
    notifyListeners();
  }

  void rename(Entry entry, String to) {
    final title = to.trim();
    if (title.isEmpty || title == entry.title) return;
    entry.title = title;
    notifyListeners();
    _db.setTitle(id: entry.id, title: title);
  }

  void setCoverColor(Entry entry, int color) {
    entry.coverColor = color;
    notifyListeners();
    _db.setCoverColor(id: entry.id, color: color);
  }

  Future<void> chooseCover(Entry entry) async {
    final file = (await _choose(multiple: false, images: true)).firstOrNull;
    final bookmark = file?.bookmark;
    final access = bookmark == null ? null : await Native.resolve(bookmark);
    if (access == null) return;
    try {
      await _setPicture(entry, access.path);
      // A new picture has its own upright side.
      for (final file in _turnFiles(entry)) {
        if (await file.exists()) await file.delete();
      }
      setCoverColor(entry, 0);
    } catch (e) {
      say('This picture cannot be used. ${messageOf(e)}');
    } finally {
      await Native.release(access.path);
    }
  }

  Future<void> _setPicture(Entry entry, String path) async {
    await _db.setCustomCover(id: entry.id, image: path, out: coverPath(entry));
    await FileImage(File(coverPath(entry))).evict();
    entry
      ..cover = Cover.chosen
      ..coverVersion += 1;
  }

  /// The picture as it was before the first turn, and the number of quarter turns.
  List<File> _turnFiles(Entry entry) => [
    File('${coverPath(entry)}.base'),
    File('${coverPath(entry)}.turns'),
  ];

  bool _isTurning = false;

  /// A quarter turn clockwise. Every turn starts from the same picture, so that nothing
  /// is lost on the way round.
  Future<void> turnCover(Entry entry) async {
    if (_isTurning || !entry.hasPicture || entry.coverColor != 0) return;
    _isTurning = true;
    final turned = File('${coverPath(entry)}.turned');
    try {
      final [base, count] = _turnFiles(entry);
      // Only a picture of the user's can have been turned before.
      var turns = 0;
      if (entry.cover == Cover.chosen && await base.exists() && await count.exists()) {
        turns = int.tryParse(await count.readAsString()) ?? 0;
      } else {
        await File(coverPath(entry)).copy(base.path);
      }
      turns = (turns + 1) % 4;
      await turned.writeAsBytes(await _turnedPicture(await base.readAsBytes(), turns));
      await _setPicture(entry, turned.path);
      await count.writeAsString('$turns');
      notifyListeners();
    } catch (e) {
      say('This picture cannot be turned. ${messageOf(e)}');
    } finally {
      if (await turned.exists()) await turned.delete();
      _isTurning = false;
    }
  }

  static Future<Uint8List> _turnedPicture(Uint8List bytes, int turns) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final image = (await codec.getNextFrame()).image;
    final w = image.width, h = image.height;
    final size = turns.isOdd ? Size(h.toDouble(), w.toDouble()) : Size(w.toDouble(), h.toDouble());
    final record = ui.PictureRecorder();
    Canvas(record)
      ..translate(size.width / 2, size.height / 2)
      ..rotate(turns * math.pi / 2)
      ..drawImage(image, Offset(-w / 2, -h / 2), Paint());
    final picture = record.endRecording();
    final result = await picture.toImage(size.width.round(), size.height.round());
    final png = await result.toByteData(format: ui.ImageByteFormat.png);
    for (final i in [image, result]) {
      i.dispose();
    }
    picture.dispose();
    codec.dispose();
    return png!.buffer.asUint8List();
  }

  /// Whether there is a cover of the book's own to go back to.
  Future<bool> hasOwnCover(Entry entry) async {
    final path = await _access(entry);
    if (path == null) return false;
    try {
      return await hasCover(path: path);
    } catch (e) {
      debugPrint('cover: $e');
      return false;
    } finally {
      await Native.release(path);
    }
  }

  /// Back to the cover the book came with.
  Future<void> originalCover(Entry entry) async {
    setCoverColor(entry, 0);
    if (entry.cover != Cover.chosen) return;
    await _db.resetCover(id: entry.id);
    await FileImage(File(coverPath(entry))).evict();
    entry
      ..cover = Cover.notMade
      ..coverVersion += 1;
    notifyListeners();
    await _makeCovers();
  }

  String coverPath(Entry e) => '$_folder/covers/${e.id}.jpg';
  bool _isMakingCovers = false;

  /// One at a time, so that opening a book does not have to wait long.
  Future<void> _makeCovers() async {
    if (_isMakingCovers) return;
    _isMakingCovers = true;
    try {
      while (true) {
        final e = [...entries, ...hidden]
            .where((e) => e.cover == Cover.notMade && !e.isMissing && !_moving.contains(e))
            .firstOrNull;
        if (e == null) break;
        var made = false;
        final path = await _access(e);
        if (path == null) continue;
        try {
          made = await _db.makeCover(id: e.id, path: path, out: coverPath(e));
        } catch (error) {
          debugPrint('$error');
        } finally {
          await Native.release(path);
        }
        if (e.cover == Cover.chosen) continue;
        e
          ..cover = made ? Cover.made : Cover.absent
          ..coverVersion += 1;
        notifyListeners();
      }
    } finally {
      _isMakingCovers = false;
    }
  }
}
