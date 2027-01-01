part of '../app_model.dart';

/// Commands of the menu and the keyboard, and what lies over the page.
mixin _Input on _Model, _Settings, _Progress, _Tabs, _Marks, _Books {
  /// Where the button went down on the page.
  Offset? pressedAt;

  /// A force click also sends a normal click when the finger lifts. It must do nothing.
  bool hasForceClicked = false;

  /// How many clicks in a row the last press on a page is.
  int clicks = 0;
  Offset _clickedAt = Offset.zero;
  Duration _clickedWhen = Duration.zero;

  void countClick(Offset at, Duration when) {
    final isNext =
        clicks > 0 &&
        when - _clickedWhen < const Duration(milliseconds: 500) &&
        (at - _clickedAt).distance < 6;
    clicks = isNext ? clicks + 1 : 1;
    _clickedAt = at;
    _clickedWhen = when;
  }

  /// The book under a point of the window.
  Reader? _readerAt(Offset at) =>
      [for (final t in visible) ?t.reader].where((r) => r.isPageAt(at)).firstOrNull;

  /// Closes what is open. This cannot wait for the focus, which Flutter takes away while
  /// the window is behind another one. Always taken: macOS sends an Esc that nobody takes
  /// back to the window, without end.
  bool _onEscape(KeyEvent e) {
    if (e.logicalKey != LogicalKeyboardKey.escape) return false;
    if (e is KeyUpEvent || _isTyping) return true;
    final reader = active?.reader;
    if (lost != null) {
      forgetLost();
    } else if (question != null) {
      answer(false);
    } else if (prompting != null) {
      answerPrompt(null);
    } else if (editing != null) {
      edit(null);
    } else if (hasSettings) {
      run('settings');
    } else if (openNote != null) {
      closeMark();
    } else if (reader?.isNoting ?? false) {
      reader!.isNoting = false;
      notifyListeners();
    } else if (panel == SidePanel.search) {
      showPanel(null);
    } else if (reader?.note != null) {
      reader!.closeNote();
    } else {
      reader?.clearMark();
    }
    return true;
  }

  // Commands

  void run(String name) {
    switch (name) {
      case 'open':
        chooseFiles();
      case 'closeTab':
        active == null ? Native.closeWindow() : close(active!);
      case 'nextPage':
        active?.reader?.turn(1);
      case 'previousPage':
        active?.reader?.turn(-1);
      case 'bookStyles':
        setOptions(options.copyWith(bookStyles: !options.bookStyles));
      case 'hyphens':
        setOptions(options.copyWith(hyphens: !options.hyphens));
      case 'copy':
        final text = active?.reader?.selectedText ?? '';
        if (text.isNotEmpty) Native.copy(text);
      case 'goBack':
        active?.reader?.goBack();
      case 'contents':
        showPanel(panel == SidePanel.contents ? null : SidePanel.contents);
      case 'marks':
        showPanel(panel == SidePanel.bookmarks ? null : SidePanel.bookmarks);
      case 'find':
        if (active == null) {
          searchFocus.requestFocus();
        } else {
          showPanel(SidePanel.search);
          findFocus.requestFocus();
        }
      case 'bookmark':
        unawaited(toggleBookmark());
      case 'addNote':
        final reader = active?.reader;
        if (reader == null || !reader.canNote) return;
        closeMark();
        // A selection that is already there is what the note is about.
        if (reader.isFlow && !reader.isNoting && reader.hasSelection) {
          if (reader.takeNote(Offset.zero) case final note?) unawaited(addNote(note));
          return;
        }
        reader.isNoting = !reader.isNoting;
        notifyListeners();
      case 'settings':
        hasSettings = !hasSettings;
        notifyListeners();
      case 'pagesAuto':
        active?.reader?.setPages(spread: Spread.auto);
      case 'pagesOne':
        active?.reader?.setPages(spread: Spread.one);
      case 'pagesTwo':
        active?.reader?.setPages(spread: Spread.two);
      case 'scroll':
        final reader = active?.reader;
        reader?.setPages(scroll: !reader.look.scroll);
      case 'coverAlone':
        final reader = active?.reader;
        reader?.setPages(coverAlone: !reader.look.coverAlone);
      case 'zoomIn':
        active?.reader?.zoomStep(1);
      case 'zoomOut':
        active?.reader?.zoomStep(-1);
      case 'zoomReset':
        active?.reader?.zoomStep(0);
      case 'themeSystem' || 'themeLight' || 'themeDark':
        setTheme(name.substring('theme'.length).toLowerCase());
      case 'nextTab':
        _step(1);
      case 'previousTab':
        _step(-1);
      case 'tab9':
        select(tabs.lastOrNull);
      default:
        // Home counts as the first tab.
        final n = int.tryParse(name.replaceFirst('tab', ''));
        if (n == 1) select(null);
        if (n != null && n > 1 && n - 2 < tabs.length) select(tabs[n - 2]);
    }
  }

  /// The panel with settings.
  bool hasSettings = false;

  /// Something lies over the page and has the events.
  bool get isCovered => hasSettings || lost != null || question != null || prompting != null;

  /// A text field has the keyboard, so arrows must not turn pages.
  void setTyping(Object field, bool to) {
    to ? _typing.add(field) : _typing.remove(field);
    // Another field may be about to take over; it must not lose the keyboard.
    if (!to) {
      scheduleMicrotask(() {
        if (_typing.isEmpty) keys.requestFocus();
      });
    }
    _syncMenu();
  }

  String _menuState = '';

  void _syncMenu() {
    final reader = active?.reader;
    final enabled = [
      'open',
      'closeTab',
      'settings',
      'themeSystem',
      'themeLight',
      'themeDark',
      'tab1',
      'tab9',
      'nextTab',
      'previousTab', //
      for (var i = 0; i < tabs.length && i < 7; i++) 'tab${i + 2}',
      // With no book on screen these size the gallery.
      if (reader != null || active == null) ...['zoomIn', 'zoomOut', 'zoomReset'],
      // The menu gets the arrows too.
      if (reader != null && !_isTyping && !isCovered) ...['nextPage', 'previousPage'],
      if (reader != null && !_isTyping) 'copy',
      'find',
      if (reader != null) ...[
        'bookmark',
        if (reader.canNote) 'addNote',
        'marks',
        'contents',
        'pagesAuto',
        'pagesOne',
        'pagesTwo',
        if (!reader.look.scroll && reader.spread == Spread.two) 'coverAlone',
        'scroll',
      ],
      if (reader != null) 'goBack',
      if (reader?.isFlow ?? false) ...['bookStyles', 'hyphens'],
    ];
    final checked = [
      if (options.bookStyles) 'bookStyles',
      if (options.hyphens) 'hyphens',
      if (reader case final r?) ...[
        r.look.scroll
            ? 'scroll'
            : switch (r.spread) {
                Spread.one => 'pagesOne',
                Spread.two => 'pagesTwo',
                Spread.unset || Spread.auto => 'pagesAuto',
              },
        if (r.isCoverAlone) 'coverAlone',
        if (panel == SidePanel.contents) 'contents',
      ],
      'theme${theme[0].toUpperCase()}${theme.substring(1)}',
    ];
    final state = '$enabled$checked';
    if (state == _menuState) return;
    _menuState = state;
    Native.setMenuState(enabled: enabled, checked: checked);
  }
}
