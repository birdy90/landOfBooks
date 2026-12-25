/// Groups of books are relative paths: names with `/` between them. Empty is the top.
library;

import 'books_folder.dart' show deepestFolder;

String nameOfGroup(String group) => group.substring(group.lastIndexOf('/') + 1);

String parentOfGroup(String group) {
  final at = group.lastIndexOf('/');
  return at < 0 ? '' : group.substring(0, at);
}

String childGroup(String parent, String name) => parent.isEmpty ? name : '$parent/$name';

/// Whether [group] is [of] or lies below it.
bool isInGroup(String group, String of) => of.isEmpty || group == of || group.startsWith('$of/');

/// [group], which lies in [from], after [from] became [to].
String movedGroup(String group, String from, String to) {
  final rest = group.substring(from.length);
  if (to.isNotEmpty) return '$to$rest';
  return rest.startsWith('/') ? rest.substring(1) : rest;
}

/// How a group is written for the user.
String groupLabel(String group) => group.split('/').join(' / ');

/// Why [name] cannot be a group in [parent], or null. A group may become a folder, so its
/// name has to be good for one on every system. [taken] are the groups there are.
String? groupNameProblem(String name, String parent, Iterable<String> taken) {
  if (name.isEmpty) return 'A group needs a name.';
  if (RegExp(r'[/\\:*?"<>|\x00-\x1f]').hasMatch(name)) {
    return 'A name cannot have any of / \\ : * ? " < > | in it.';
  }
  if (name.startsWith('.') || name.endsWith('.')) {
    return 'A name cannot begin or end with a dot.';
  }
  if (RegExp(r'^(con|prn|aux|nul|com\d|lpt\d)(\..*)?$', caseSensitive: false).hasMatch(name)) {
    return 'Windows keeps this name for itself.';
  }
  if (name.length > 120) return 'This name is too long.';
  if (parent.split('/').length >= deepestFolder) return 'Groups cannot be nested that deep.';
  final wanted = childGroup(parent, name).toLowerCase();
  if (taken.any((g) => g.toLowerCase() == wanted)) return 'There is a group of this name already.';
  return null;
}
