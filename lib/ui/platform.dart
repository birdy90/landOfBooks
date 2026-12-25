import 'dart:io';

/// What differs in the words and keys of the systems.
final isMac = Platform.isMacOS;

/// The last part of a path.
String fileName(String path) => path.split(Platform.pathSeparator).last;

/// A shortcut as the system writes it, with Command on macOS and Ctrl elsewhere.
String shortcut(String key, {bool shift = false}) =>
    isMac ? '${shift ? '⇧' : ''}⌘$key' : 'Ctrl+${shift ? 'Shift+' : ''}$key';

/// The name of the file manager in "Show in …".
final fileManager = isMac
    ? 'Finder'
    : Platform.isWindows
    ? 'Explorer'
    : 'Files';
