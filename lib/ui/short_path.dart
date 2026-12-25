import 'dart:io';

final _home = Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'] ?? '';

/// A path for one line: from `~`, and without its beginning when it is longer than [most],
/// since the name at the end says the most.
String shortPath(String path, [int most = 40]) {
  final separator = Platform.pathSeparator;
  // The sandbox gives the app another HOME on macOS.
  var full = path.replaceFirst(RegExp(r'^/Users/[^/]+'), '~');
  if (_home.isNotEmpty && full.startsWith('$_home$separator')) {
    full = '~${full.substring(_home.length)}';
  }
  if (full.length <= most) return full;
  final parts = full.split(separator);
  var end = parts.removeLast();
  while (parts.isNotEmpty && end.length + parts.last.length < most - 2) {
    end = '${parts.removeLast()}$separator$end';
  }
  return '…$separator$end';
}
